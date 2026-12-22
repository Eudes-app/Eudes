#!/usr/bin/env python3
"""Sécurité des modèles locaux : contrôles statiques hors ligne et scan local GGUF.

Deux commandes :

  verify      contrôles statiques, sans réseau et sans télécharger de modèle :
              manifeste cohérent avec le catalogue Swift, gabarits épinglés présents
              et conformes, Bonsai 8B refusé, ressources Xcode et CI en place.
              C'est la seule commande exécutée par la CI (automation-checks.yml).

  scan-local  scan complet d'un fichier GGUF déjà présent localement avec le
              scanner épinglé gguf-radar==0.2.7. Refus (fail closed) de tout rapport
              non CLEAN, de tout fichier non analysé, de toute erreur de rapport, de
              tout checksum incorrect et de tout gabarit différent du gabarit épinglé.
              Le scan n'a jamais lieu en CI : il exige les poids téléchargés.

Contrat du scanner (injectable via --scanner pour les tests, sans réseau) : la
commande est appelée avec le chemin du fichier GGUF en dernier argument et doit
imprimer sur stdout un rapport JSON :

  {
    "scanner": {"name": "gguf-radar", "version": "0.2.7"},
    "files": [{"path": "...", "status": "CLEAN", "sha256": "<64 hex>",
               "chat_template": "...", "findings": [], "error": null}],
    "errors": []
  }

Par défaut le scanner est `python3 -m gguf_radar --json` (version épinglée
vérifiée dans le rapport : tout écart est refusé).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MANIFEST_PATH = os.path.join(ROOT, "tools", "model-security-manifest.json")
CATALOG_PATH = os.path.join(ROOT, "ios", "Eudes", "Services", "LocalModelCatalog.swift")
TEMPLATES_DIR = os.path.join(ROOT, "ios", "Eudes", "Resources", "ChatTemplates")
PBXPROJ_PATH = os.path.join(ROOT, "ios", "Eudes.xcodeproj", "project.pbxproj")
WORKFLOW_PATH = os.path.join(ROOT, ".github", "workflows", "automation-checks.yml")
POCKETTTS_PATH = os.path.join(ROOT, "ios", "Eudes", "Services", "PocketTTS.swift")
ENGINE_PATH = os.path.join(ROOT, "ios", "Eudes", "Services", "LocalLlamaEngine.swift")

# Scanner épinglé : toute autre version déclarée par le rapport est refusée.
SCANNER_NAME = "gguf-radar"
SCANNER_VERSION = "0.2.7"
SCANNER_PIN = f"{SCANNER_NAME}=={SCANNER_VERSION}"
DEFAULT_SCANNER = [sys.executable, "-m", "gguf_radar", "--json"]

# Invariants du manifeste pour l'issue #170 : toute évolution du catalogue met à
# jour le manifeste ET ces constantes, jamais l'inverse.
EXPECTED_MODEL_COUNT = 12
EXPECTED_ASSET_COUNT = 16

HEX40 = re.compile(r"^[0-9a-f]{40}$")
HEX64 = re.compile(r"^[0-9a-f]{64}$")

MODEL_RE = re.compile(
    r'static let (\w+) = Model\(id: "([^"]+)".*?repository: "([^"]+)", revision: "([^"]+)", assets: \[(.*?)\]',
    re.S,
)
ASSET_RE = re.compile(r'Asset\(filename: "([^"]+)", size: ([\d_]+),\s*sha256: "([0-9a-f]{64})"\)')
DENIED_RE = re.compile(
    r'DeniedModel\(id: "([^"]+)", repository: "([^"]+)",\s*revision: "([^"]+)",\s*reason: "([^"]+)"\)'
)


def sha256_file(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1_048_576), b""):
            digest.update(chunk)
    return digest.hexdigest()


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def read(path: str) -> str:
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def parse_catalog(source: str | None = None) -> tuple[list[dict], list[dict]]:
    """Extrait (modèles, modèles refusés) du catalogue Swift, sans l'exécuter."""
    source = read(CATALOG_PATH) if source is None else source
    models = []
    for match in MODEL_RE.finditer(source):
        name, model_id, repository, revision, assets_block = match.groups()
        assets = [
            {"filename": filename, "size": int(size.replace("_", "")), "sha256": digest}
            for filename, size, digest in ASSET_RE.findall(assets_block)
        ]
        models.append({"id": model_id, "name": name, "repository": repository,
                       "revision": revision, "assets": assets})
    denied = [
        {"id": model_id, "repository": repository, "revision": revision, "reason": reason}
        for model_id, repository, revision, reason in DENIED_RE.findall(source)
    ]
    return models, denied


def load_manifest() -> dict:
    return json.loads(read(MANIFEST_PATH))


def check_verify(manifest: dict | None = None) -> list[str]:
    """Contrôles statiques hors ligne. Renvoie la liste des écarts (vide = OK)."""
    problems: list[str] = []
    manifest = load_manifest() if manifest is None else manifest
    catalog, denied = parse_catalog()

    # --- structure du manifeste ---
    if manifest.get("version") != 1:
        problems.append("manifeste : version inconnue")
    scanner = manifest.get("scanner", {})
    if scanner.get("name") != SCANNER_NAME or scanner.get("version") != SCANNER_VERSION \
            or scanner.get("pin") != SCANNER_PIN:
        problems.append(f"manifeste : scanner non épinglé sur {SCANNER_PIN}")

    manifest_models = manifest.get("models", [])
    manifest_denied = manifest.get("deniedModels", [])

    # --- invariants de taille (issue #170) ---
    if len(manifest_models) != EXPECTED_MODEL_COUNT:
        problems.append(f"manifeste : {len(manifest_models)} modèles au lieu de {EXPECTED_MODEL_COUNT}")
    asset_total = sum(len(m.get("assets", [])) for m in manifest_models)
    if asset_total != EXPECTED_ASSET_COUNT:
        problems.append(f"manifeste : {asset_total} assets au lieu de {EXPECTED_ASSET_COUNT}")

    # --- manifeste ↔ catalogue Swift ---
    by_id = {m["id"]: m for m in manifest_models}
    catalog_ids = {m["id"] for m in catalog}
    if catalog_ids != set(by_id):
        problems.append(f"modèles hors manifeste : {sorted(catalog_ids - set(by_id))} ; "
                        f"modèles du manifeste absents du catalogue : {sorted(set(by_id) - catalog_ids)}")
    for model in catalog:
        entry = by_id.get(model["id"])
        if entry is None:
            continue
        if entry.get("repository") != model["repository"]:
            problems.append(f"{model['id']} : dépôt manifeste ≠ catalogue")
        if entry.get("revision") != model["revision"] or not HEX40.match(model["revision"]):
            problems.append(f"{model['id']} : révision manifeste ≠ catalogue ou non épinglée (40 hex)")
        catalog_assets = {a["filename"]: a for a in model["assets"]}
        manifest_assets = {a["filename"]: a for a in entry.get("assets", [])}
        if set(catalog_assets) != set(manifest_assets):
            problems.append(f"{model['id']} : fichiers d'assets différents entre manifeste et catalogue")
        for filename, asset in catalog_assets.items():
            other = manifest_assets.get(filename)
            if other and (other.get("size") != asset["size"] or other.get("sha256") != asset["sha256"]):
                problems.append(f"{model['id']}/{filename} : taille ou SHA-256 différent du manifeste")
            if not HEX64.match(asset["sha256"]):
                problems.append(f"{model['id']}/{filename} : SHA-256 mal formée")

    # --- modèles refusés ---
    catalog_denied_ids = {d["id"] for d in denied}
    manifest_denied_ids = {d["id"] for d in manifest_denied}
    if catalog_denied_ids != manifest_denied_ids:
        problems.append("deniedModels : divergence entre le manifeste et le catalogue Swift")
    if catalog_denied_ids & catalog_ids:
        problems.append(f"modèle refusé encore dans le catalogue : {sorted(catalog_denied_ids & catalog_ids)}")
    for denied_entry in manifest_denied:
        if not HEX40.match(denied_entry.get("revision", "")):
            problems.append(f"deniedModels/{denied_entry['id']} : révision non épinglée")
        if not denied_entry.get("reason"):
            problems.append(f"deniedModels/{denied_entry['id']} : raison manquante")
    if "bonsai_8b" not in manifest_denied_ids:
        problems.append("deniedModels : bonsai_8b doit rester refusé (scan local CLEAN requis avant réintroduction)")

    # --- gabarits épinglés ---
    template_files = sorted(f for f in os.listdir(TEMPLATES_DIR) if f.endswith(".jinja")) if os.path.isdir(TEMPLATES_DIR) else []
    expected_templates = {f"{m['id']}.jinja" for m in manifest_models}
    if set(template_files) != expected_templates:
        problems.append(f"gabarits : fichiers {sorted(template_files)} ≠ modèles {sorted(expected_templates)}")
    for model in manifest_models:
        template = model.get("template", {})
        path = os.path.join(TEMPLATES_DIR, template.get("file", ""))
        if not template.get("file") or not os.path.isfile(path):
            problems.append(f"{model['id']} : gabarit épinglé manquant")
            continue
        actual = sha256_file(path)
        if template.get("sha256") != actual:
            problems.append(f"{model['id']} : SHA-256 du gabarit {template.get('file')} ≠ manifeste ({actual})")

    # --- politique de scan local ---
    for model in manifest_models:
        scan = model.get("fullLocalScan")
        report = model.get("reportSHA256")
        if scan not in ("not-run", "clean"):
            problems.append(f"{model['id']} : fullLocalScan doit être 'not-run' (asset existant) ou 'clean' (nouvel asset)")
        if scan == "clean" and not (isinstance(report, str) and HEX64.match(report)):
            problems.append(f"{model['id']} : fullLocalScan=clean exige l'empreinte SHA-256 du rapport")
        if scan == "not-run" and report is not None:
            problems.append(f"{model['id']} : fullLocalScan=not-run ne porte pas d'empreinte de rapport")

    # --- ressources Xcode et CI ---
    pbxproj = read(PBXPROJ_PATH)
    if "Eudes/Resources/ChatTemplates" not in pbxproj or "lastKnownFileType = folder; path = Eudes/Resources/ChatTemplates" not in pbxproj:
        problems.append("project.pbxproj : le dossier Eudes/Resources/ChatTemplates n'est pas une ressource du bundle")
    workflow = read(WORKFLOW_PATH)
    if "model_security.py verify" not in workflow:
        problems.append("automation-checks.yml : l'étape 'model_security.py verify' manque")
    if "scan-local" in workflow:
        problems.append("automation-checks.yml : la CI ne doit exécuter que les contrôles statiques, jamais scan-local")

    # --- câblage Swift ---
    if "deniedModels" not in read(CATALOG_PATH) or "LocalModelTemplates" not in read(CATALOG_PATH):
        problems.append("LocalModelCatalog.swift : deniedModels / LocalModelTemplates manquants")
    if "requireVerifiedAssets" not in read(POCKETTTS_PATH):
        problems.append("PocketTTS.swift : la re-vérification avant chargement Core ML (requireVerifiedAssets) manque")
    if "VerificationCache" not in read(ENGINE_PATH):
        problems.append("LocalLlamaEngine.swift : la re-vérification avant chargement des poids manque")

    return problems


def report_fingerprint(report: dict) -> str:
    """Empreinte SHA-256 du rapport canonique (clés triées), à épingler dans le manifeste."""
    canonical = json.dumps(report, sort_keys=True, ensure_ascii=False, separators=(",", ":"))
    return sha256_text(canonical)


def check_scan_report(report: dict, gguf_path: str, model_id: str | None,
                      expect_sha256: str | None) -> tuple[list[str], str | None]:
    """Fail closed : renvoie (problèmes, empreinte du rapport)."""
    problems: list[str] = []
    scanner = report.get("scanner", {})
    if scanner.get("name") != SCANNER_NAME or scanner.get("version") != SCANNER_VERSION:
        problems.append(f"scanner non épinglé : {scanner.get('name')} {scanner.get('version')} (attendu {SCANNER_PIN})")
    if report.get("errors"):
        problems.append(f"erreurs de rapport : {report['errors']}")
    files = report.get("files")
    if not isinstance(files, list) or not files:
        problems.append("rapport sans fichier analysé")
        return problems, None
    analyzed = {os.path.basename(f.get("path", "")) for f in files}
    if os.path.basename(gguf_path) not in analyzed:
        problems.append(f"{os.path.basename(gguf_path)} absent des fichiers analysés")
    for entry in files:
        name = os.path.basename(entry.get("path", "?"))
        if entry.get("error"):
            problems.append(f"{name} : erreur de scan : {entry['error']}")
        if entry.get("status") != "CLEAN":
            problems.append(f"{name} : statut {entry.get('status')!r} ≠ CLEAN (findings : {entry.get('findings')})")
        digest = entry.get("sha256")
        if not (isinstance(digest, str) and HEX64.match(digest)):
            problems.append(f"{name} : empreinte SHA-256 absente ou mal formée dans le rapport")
    actual = sha256_file(gguf_path)
    for entry in files:
        if os.path.basename(entry.get("path", "")) == os.path.basename(gguf_path):
            if entry.get("sha256") and entry["sha256"] != actual:
                problems.append(f"checksum du rapport ≠ SHA-256 réel du fichier ({actual})")
    if expect_sha256 and actual != expect_sha256.lower():
        problems.append(f"checksum incorrect : attendu {expect_sha256}, réel {actual}")
    if model_id:
        entry = next((f for f in files if os.path.basename(f.get("path", "")) == os.path.basename(gguf_path)), None)
        scanned_template = (entry or {}).get("chat_template")
        pinned_path = os.path.join(TEMPLATES_DIR, f"{model_id}.jinja")
        if not os.path.isfile(pinned_path):
            problems.append(f"{model_id} : gabarit épinglé introuvable ({pinned_path})")
        elif scanned_template is None:
            problems.append(f"{model_id} : le rapport n'a pas extrait de gabarit du GGUF")
        elif scanned_template != read(pinned_path):
            problems.append(f"{model_id} : gabarit du GGUF différent du gabarit épinglé — refus")
    fingerprint = report_fingerprint(report)
    return problems, fingerprint


def run_scan(gguf_path: str, model_id: str | None, scanner: list[str]) -> int:
    if not os.path.isfile(gguf_path):
        print(f"scan-local : fichier introuvable : {gguf_path}", file=sys.stderr)
        return 1
    expect_sha256 = None
    if model_id:
        for model in load_manifest().get("models", []):
            if model["id"] == model_id:
                assets = model.get("assets", [])
                if assets:
                    expect_sha256 = assets[0].get("sha256")
    cmd = [*scanner, gguf_path]
    try:
        completed = subprocess.run(cmd, capture_output=True, text=True, timeout=3600)
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f"scan-local : scanner inutilisable ({' '.join(cmd)}) : {error}", file=sys.stderr)
        return 1
    if completed.returncode != 0:
        print(f"scan-local : le scanner a échoué (code {completed.returncode}) : {completed.stderr.strip()}", file=sys.stderr)
        return 1
    try:
        report = json.loads(completed.stdout)
    except json.JSONDecodeError as error:
        print(f"scan-local : rapport illisible (JSON) : {error}", file=sys.stderr)
        return 1
    problems, fingerprint = check_scan_report(report, gguf_path, model_id, expect_sha256)
    if problems:
        for problem in problems:
            print(f"scan-local REFUS : {problem}", file=sys.stderr)
        return 1
    print(f"scan-local OK : {os.path.basename(gguf_path)} CLEAN"
          + (f" (modèle {model_id}, gabarit conforme au épinglé)" if model_id else "")
          + f" — empreinte du rapport : {fingerprint}")
    print("à épingler dans tools/model-security-manifest.json : fullLocalScan=\"clean\", reportSHA256=<empreinte ci-dessus>")
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("verify", help="contrôles statiques hors ligne (CI)")

    scan = sub.add_parser("scan-local", help="scan complet d'un GGUF local avec gguf-radar épinglé")
    scan.add_argument("gguf", help="chemin du fichier GGUF local (jamais téléchargé par l'outil)")
    scan.add_argument("--model-id", default=None,
                      help="identifiant du catalogue : vérifie le checksum épinglé et le gabarit extrait")
    scan.add_argument("--scanner", nargs="+", default=DEFAULT_SCANNER, metavar="CMD",
                      help=f"commande du scanner émettant le rapport JSON (défaut : {' '.join(DEFAULT_SCANNER)})")

    args = parser.parse_args(argv)
    if args.command == "verify":
        problems = check_verify()
        if problems:
            for problem in problems:
                print(f"verify REFUS : {problem}", file=sys.stderr)
            return 1
        manifest = load_manifest()
        models = manifest.get("models", [])
        assets = sum(len(m.get("assets", [])) for m in models)
        print(f"verify OK : {len(models)} modèles, {assets} assets, "
              f"{len(manifest.get('deniedModels', []))} modèle(s) refusé(s), "
              f"scanner épinglé {SCANNER_PIN}, contrôles hors ligne uniquement.")
        return 0
    if args.command == "scan-local":
        return run_scan(args.gguf, args.model_id, args.scanner)
    return 2


if __name__ == "__main__":
    sys.exit(main())

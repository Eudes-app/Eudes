# Les tests de scan passent par un faux scanner (script local) : aucun accès réseau.
import json
import os
import stat
import sys
import tempfile
import unittest

TOOLS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools")
sys.path.insert(0, TOOLS)
import model_security as ms  # noqa: E402


def make_report(status="CLEAN", sha256=None, template=None, error=None, errors=None, version=ms.SCANNER_VERSION):
    entry = {"path": "modele.gguf", "status": status, "findings": [], "error": error}
    if sha256 is not None:
        entry["sha256"] = sha256
    if template is not None:
        entry["chat_template"] = template
    return {
        "scanner": {"name": ms.SCANNER_NAME, "version": version},
        "files": [entry],
        "errors": errors or [],
    }


class FakeScanner:
    """Écrit un faux scanner qui imprime un rapport JSON fixe sur stdout."""

    def __init__(self, directory, report=None, stdout="", returncode=0):
        self.path = os.path.join(directory, "faux_scanner.py")
        payload = report if report is not None else stdout
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write(
                "import json, sys\n"
                f"payload = json.loads({json.dumps(json.dumps(payload))})\n"
                "if isinstance(payload, str):\n"
                "    sys.stdout.write(payload)\n"
                "else:\n"
                "    sys.stdout.write(json.dumps(payload))\n"
                f"sys.exit({returncode})\n"
            )
        os.chmod(self.path, os.stat(self.path).st_mode | stat.S_IXUSR)

    def command(self):
        return [sys.executable, self.path]


class VerifyTests(unittest.TestCase):
    def test_pinned_manifest_passes_static_checks(self):
        self.assertEqual(ms.check_verify(), [])

    def test_tampered_template_digest_is_refused(self):
        manifest = ms.load_manifest()
        manifest["models"][0]["template"]["sha256"] = "0" * 64
        problems = ms.check_verify(manifest)
        self.assertTrue(any("gabarit" in p for p in problems), problems)

    def test_missing_model_in_manifest_is_refused(self):
        manifest = ms.load_manifest()
        manifest["models"] = manifest["models"][:-1]
        problems = ms.check_verify(manifest)
        self.assertTrue(any("11 modèles" in p for p in problems), problems)

    def test_denied_model_back_in_catalog_is_refused(self):
        manifest = ms.load_manifest()
        denied = manifest["deniedModels"].pop(0)
        self.assertEqual(denied["id"], "bonsai_8b")
        problems = ms.check_verify(manifest)
        self.assertTrue(any("bonsai_8b" in p for p in problems), problems)

    def test_wrong_scanner_pin_is_refused(self):
        manifest = ms.load_manifest()
        manifest["scanner"]["version"] = "9.9.9"
        manifest["scanner"]["pin"] = "gguf-radar==9.9.9"
        problems = ms.check_verify(manifest)
        self.assertTrue(any("scanner" in p for p in problems), problems)

    def test_new_asset_without_clean_scan_is_refused(self):
        manifest = ms.load_manifest()
        manifest["models"][0]["fullLocalScan"] = "clean"
        manifest["models"][0]["reportSHA256"] = None
        problems = ms.check_verify(manifest)
        self.assertTrue(any("reportSHA256" in p or "empreinte" in p for p in problems), problems)

    def test_catalog_parser_reads_twelve_models_and_sixteen_assets(self):
        catalog, denied = ms.parse_catalog()
        self.assertEqual(len(catalog), 12)
        self.assertEqual(sum(len(m["assets"]) for m in catalog), 16)
        self.assertEqual([d["id"] for d in denied], ["bonsai_8b"])
        self.assertNotIn("bonsai_8b", {m["id"] for m in catalog})
        for model in catalog:
            self.assertRegex(model["revision"], r"^[0-9a-f]{40}$")
            for asset in model["assets"]:
                self.assertRegex(asset["sha256"], r"^[0-9a-f]{64}$")
                self.assertGreater(asset["size"], 0)


class ScanReportTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.gguf = os.path.join(self.tmp.name, "modele.gguf")
        with open(self.gguf, "wb") as handle:
            handle.write(b"contenu de test")
        self.digest = ms.sha256_file(self.gguf)

    def test_clean_report_is_accepted(self):
        report = make_report(sha256=self.digest)
        problems, fingerprint = ms.check_scan_report(report, self.gguf, None, None)
        self.assertEqual(problems, [])
        self.assertRegex(fingerprint, r"^[0-9a-f]{64}$")

    def test_non_clean_status_is_refused(self):
        for status in ("SUSPICIOUS", "MALICIOUS", "UNKNOWN", ""):
            problems, _ = ms.check_scan_report(make_report(status=status, sha256=self.digest), self.gguf, None, None)
            self.assertTrue(any("CLEAN" in p for p in problems), status)

    def test_file_not_analyzed_is_refused(self):
        report = make_report(sha256=self.digest)
        report["files"][0]["path"] = "autre.gguf"
        problems, _ = ms.check_scan_report(report, self.gguf, None, None)
        self.assertTrue(any("absent" in p for p in problems), problems)

    def test_report_errors_are_refused(self):
        problems, _ = ms.check_scan_report(make_report(sha256=self.digest, errors=["boom"]), self.gguf, None, None)
        self.assertTrue(any("erreurs de rapport" in p for p in problems), problems)

    def test_entry_error_is_refused(self):
        problems, _ = ms.check_scan_report(make_report(sha256=self.digest, error="parse fail"), self.gguf, None, None)
        self.assertTrue(any("erreur de scan" in p for p in problems), problems)

    def test_wrong_checksum_is_refused(self):
        problems, _ = ms.check_scan_report(make_report(sha256="0" * 64), self.gguf, None, None)
        self.assertTrue(any("checksum" in p for p in problems), problems)
        problems, _ = ms.check_scan_report(make_report(sha256=self.digest), self.gguf, None, "1" * 64)
        self.assertTrue(any("checksum incorrect" in p for p in problems), problems)

    def test_wrong_scanner_version_is_refused(self):
        problems, _ = ms.check_scan_report(make_report(sha256=self.digest, version="0.2.6"), self.gguf, None, None)
        self.assertTrue(any("scanner" in p for p in problems), problems)

    def test_missing_sha256_in_report_is_refused(self):
        problems, _ = ms.check_scan_report(make_report(), self.gguf, None, None)
        self.assertTrue(any("SHA-256" in p for p in problems), problems)

    def test_template_mismatch_is_refused_and_match_accepted(self):
        pinned = ms.read(os.path.join(ms.TEMPLATES_DIR, "lfm3-text.jinja"))
        report = make_report(sha256=self.digest, template=pinned + " ")
        problems, _ = ms.check_scan_report(report, self.gguf, "lfm3-text", None)
        self.assertTrue(any("gabarit" in p for p in problems), problems)
        report = make_report(sha256=self.digest, template=pinned)
        problems, _ = ms.check_scan_report(report, self.gguf, "lfm3-text", None)
        self.assertEqual(problems, [])

    def test_missing_template_extraction_is_refused(self):
        problems, _ = ms.check_scan_report(make_report(sha256=self.digest), self.gguf, "lfm3-text", None)
        self.assertTrue(any("gabarit" in p for p in problems), problems)


class ScanLocalTests(unittest.TestCase):
    """Bout en bout avec un faux scanner, sans réseau."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.gguf = os.path.join(self.tmp.name, "modele.gguf")
        with open(self.gguf, "wb") as handle:
            handle.write(b"contenu de test")
        self.digest = ms.sha256_file(self.gguf)

    def run_scan(self, scanner_command, model_id=None):
        return ms.run_scan(self.gguf, model_id, scanner_command)

    def test_clean_scan_succeeds(self):
        scanner = FakeScanner(self.tmp.name, report=make_report(sha256=self.digest))
        self.assertEqual(self.run_scan(scanner.command()), 0)

    def test_suspicious_scan_is_refused(self):
        scanner = FakeScanner(self.tmp.name, report=make_report(status="SUSPICIOUS", sha256=self.digest))
        self.assertEqual(self.run_scan(scanner.command()), 1)

    def test_unreadable_report_is_refused(self):
        scanner = FakeScanner(self.tmp.name, stdout="pas du json {{{")
        self.assertEqual(self.run_scan(scanner.command()), 1)

    def test_failing_scanner_is_refused(self):
        scanner = FakeScanner(self.tmp.name, report=make_report(sha256=self.digest), returncode=2)
        self.assertEqual(self.run_scan(scanner.command()), 1)

    def test_model_id_enforces_pinned_checksum(self):
        # Le manifeste épingle le SHA-256 de l'asset réel de lfm3-text : un fichier
        # local différent doit être refusé même si le rapport est CLEAN.
        scanner = FakeScanner(self.tmp.name, report=make_report(sha256=self.digest))
        self.assertEqual(self.run_scan(scanner.command(), model_id="lfm3-text"), 1)

    def test_missing_file_is_refused(self):
        scanner = FakeScanner(self.tmp.name, report=make_report(sha256=self.digest))
        self.assertEqual(ms.run_scan(os.path.join(self.tmp.name, "absent.gguf"), None, scanner.command()), 1)


if __name__ == "__main__":
    unittest.main()

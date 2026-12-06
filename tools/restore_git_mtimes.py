#!/usr/bin/env python3
"""Restaure les mtimes des fichiers suivis par Git à leur date de dernier commit.

Après un `actions/checkout`, tous les fichiers portent l'horodatage courant, ce
qui invalide le cache DerivedData de Xcode/llbuild. Normaliser les mtimes d'après
l'historique Git garantit que seuls les fichiers réellement modifiés par une PR
sont plus récents que les objets compilés restaurés depuis `main`.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from pathlib import Path


def tracked_files(repo_root: Path, paths: list[str]) -> set[str]:
    cmd = ["git", "-C", str(repo_root), "ls-files", "-z"]
    if paths:
        cmd.extend(["--", *paths])
    raw = subprocess.check_output(cmd)
    return {entry.decode("utf-8", errors="surrogateescape") for entry in raw.split(b"\0") if entry}


def collect_commit_mtimes(repo_root: Path, paths: list[str], remaining: set[str]) -> dict[str, int]:
    if not remaining:
        return {}
    cmd = [
        "git",
        "-C",
        str(repo_root),
        "log",
        "--no-renames",
        "-m",
        "--first-parent",
        "--format=%x00COMMIT:%ct",
        "--name-only",
        "-z",
    ]
    if paths:
        cmd.extend(["--", *paths])

    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE)
    assert proc.stdout is not None
    mtimes: dict[str, int] = {}
    current_ts: int | None = None
    buf = b""

    try:
        while remaining:
            chunk = proc.stdout.read(65536)
            if not chunk:
                break
            buf += chunk
            parts = buf.split(b"\0")
            buf = parts.pop()
            for token in parts:
                if not token:
                    continue
                if token.startswith(b"COMMIT:"):
                    current_ts = int(token[7:].strip())
                    continue
                if token.startswith(b"\nCOMMIT:"):
                    current_ts = int(token[8:].strip())
                    continue
                if current_ts is None:
                    continue
                rel = token.decode("utf-8", errors="surrogateescape").lstrip("\n")
                if rel in remaining:
                    mtimes[rel] = current_ts
                    remaining.remove(rel)
                    if not remaining:
                        break
        if buf and remaining and current_ts is not None:
            rel = buf.decode("utf-8", errors="surrogateescape").lstrip("\n")
            if rel in remaining:
                mtimes[rel] = current_ts
                remaining.remove(rel)
    finally:
        proc.stdout.close()
        if proc.poll() is None:
            proc.terminate()
        proc.wait()

    return mtimes


def restore_mtimes(repo_root: Path, paths: list[str]) -> int:
    files = tracked_files(repo_root, paths)
    mtimes = collect_commit_mtimes(repo_root, paths, set(files))
    updated = 0
    for rel, ts in mtimes.items():
        target = repo_root / rel
        if target.is_file() and not target.is_symlink():
            os.utime(target, (ts, ts))
            updated += 1
    return updated


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--repo",
        type=Path,
        default=Path.cwd(),
        help="Racine du dépôt Git (par défaut : répertoire courant).",
    )
    parser.add_argument(
        "paths",
        nargs="*",
        default=["ios"],
        help="Chemins relatifs à normaliser (par défaut : ios).",
    )
    args = parser.parse_args(argv)
    count = restore_mtimes(args.repo.resolve(), args.paths)
    print(f"Normalized mtimes for {count} tracked file(s).")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Refuse un message de commit hors convention Conventional Commits (issue #60).

Deux modes :

  --file FICHIER     message lu depuis un fichier (hook commit-msg)
  --message TEXTE    message passé directement (tests, contrôle manuel)

Seule la première ligne est contrôlée : `<type>(<scope>): <sujet>`. Les références
d'issue vont dans le corps du message, jamais dans l'en-tête. Les commits de fusion
et les revert générés par GitHub sont exemptés. Le compte rendu explique la règle,
il ne cite que la structure, jamais de donnée personnelle.
"""
from __future__ import annotations

import argparse
import re
import sys

TYPES = ("feat", "fix", "docs", "style", "refactor", "perf", "test", "build", "ci", "chore", "revert")

HEADER = re.compile(r"^(?P<type>[a-z]+)(?:\((?P<scope>[a-z0-9]+(?:-[a-z0-9]+)*)\))?: (?P<subject>\S.*)$")

MERGE_COMMIT = re.compile(r"^Merge ")
GENERATED_REVERT = re.compile(r'^Revert "')


def validate(message: str) -> list[str]:
    lines = message.splitlines()
    header = lines[0] if lines else ""
    if not header.strip():
        return ["le message est vide"]
    if MERGE_COMMIT.match(header) or GENERATED_REVERT.match(header):
        return []
    match = HEADER.match(header)
    if not match:
        return ["en-tête attendu : <type>(<scope>): <sujet> — scope facultatif, en kebab-case"]
    errors = []
    commit_type = match.group("type")
    if commit_type not in TYPES:
        errors.append(f"type « {commit_type} » non autorisé — types : {', '.join(TYPES)}")
    subject = match.group("subject")
    if subject.rstrip().endswith("."):
        errors.append("le sujet ne doit pas se terminer par un point")
    return errors


def report(errors: list[str]) -> int:
    if not errors:
        print("Message de commit conforme.")
        return 0
    print("Message de commit non conforme :")
    for error in errors:
        print(f"  - {error}")
    print("Convention : <type>(<scope>): <sujet>, sujet en français, impératif, sans point final.")
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--file", metavar="FICHIER", help="message de commit lu depuis un fichier")
    group.add_argument("--message", metavar="TEXTE", help="message de commit passé directement")
    args = parser.parse_args()

    if args.file:
        try:
            with open(args.file, encoding="utf-8", errors="ignore") as handle:
                message = handle.read()
        except OSError:
            return report(["fichier de message illisible"])
    else:
        message = args.message
    return report(validate(message))


if __name__ == "__main__":
    sys.exit(main())

import subprocess
import sys
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SCRIPT = REPO / "tools" / "check_commit_message.py"
sys.path.insert(0, str(REPO / "tools"))

from check_commit_message import validate  # noqa: E402


class ValidateTests(unittest.TestCase):
    def test_conforming_headers_are_accepted(self):
        for message in (
            "feat(chat): alerte de contexte à 80 %",
            "fix(settings): libellé du contexte et seuil partagé",
            "chore: imposer le format Conventional Commits",
            "revert: mauvaise idée",
        ):
            with self.subTest(message=message):
                self.assertEqual(validate(message), [])

    def test_body_with_issue_reference_is_allowed(self):
        message = "feat(chat): alerte de contexte à 80 %\n\nCorps avec référence issue #60\net Closes #60."
        self.assertEqual(validate(message), [])

    def test_merge_commits_and_generated_reverts_are_exempt(self):
        self.assertEqual(validate("Merge pull request #81 from Eudes-app/feat/x"), [])
        self.assertEqual(validate('Revert "feat(chat): alerte de contexte à 80 %"'), [])

    def test_unknown_type_is_rejected(self):
        errors = validate("feature(chat): alerte de contexte")
        self.assertTrue(any("non autorisé" in error for error in errors))

    def test_missing_space_after_colon_is_rejected(self):
        errors = validate("feat(chat):alerte de contexte")
        self.assertTrue(any("en-tête attendu" in error for error in errors))

    def test_uppercase_scope_is_rejected(self):
        errors = validate("feat(Chat): alerte de contexte")
        self.assertTrue(any("en-tête attendu" in error for error in errors))

    def test_trailing_period_is_rejected(self):
        errors = validate("fix: corriger le libellé.")
        self.assertTrue(any("point" in error for error in errors))

    def test_empty_message_is_rejected(self):
        self.assertEqual(validate(""), ["le message est vide"])


class CliTests(unittest.TestCase):
    def run_script(self, *arguments):
        return subprocess.run([sys.executable, str(SCRIPT), *arguments],
                              capture_output=True, text=True)

    def test_cli_accepts_a_conforming_message(self):
        result = self.run_script("--message", "docs: documenter la convention de commits")
        self.assertEqual(result.returncode, 0)

    def test_cli_rejects_a_non_conforming_message(self):
        result = self.run_script("--message", "Modèles : ajouter un provider")
        self.assertEqual(result.returncode, 1)
        self.assertIn("non conforme", result.stdout)


if __name__ == "__main__":
    unittest.main()

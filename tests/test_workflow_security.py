import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IOS_WORKFLOW = ROOT / ".github" / "workflows" / "ios.yml"


class ScreenshotPublishSecurityTests(unittest.TestCase):
    def test_publish_job_checks_out_base_commit(self):
        text = IOS_WORKFLOW.read_text(encoding="utf-8")
        match = re.search(
            r"^  publish-screenshots:\n(.*?)(?=^  [A-Za-z0-9_-]+:|\Z)",
            text,
            re.MULTILINE | re.DOTALL,
        )
        self.assertIsNotNone(match, "job publish-screenshots introuvable")
        job = match.group(1)
        # Le jeton d'écriture ne doit jamais exécuter le script fourni par la PR.
        self.assertIn("ref: ${{ github.event.pull_request.base.sha }}", job)
        self.assertNotIn("ref: ${{ github.event.pull_request.head.sha }}", job)
        self.assertIn("persist-credentials: true", job)


if __name__ == "__main__":
    unittest.main()

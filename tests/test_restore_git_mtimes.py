import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from tools.restore_git_mtimes import restore_mtimes


def _git(repo: Path, *args: str, date: str | None = None) -> None:
    env = os.environ.copy()
    env.setdefault("GIT_AUTHOR_NAME", "Test")
    env.setdefault("GIT_AUTHOR_EMAIL", "test@users.noreply.github.com")
    env.setdefault("GIT_COMMITTER_NAME", "Test")
    env.setdefault("GIT_COMMITTER_EMAIL", "test@users.noreply.github.com")
    if date is not None:
        env["GIT_AUTHOR_DATE"] = date
        env["GIT_COMMITTER_DATE"] = date
    subprocess.run(
        ["git", "-C", str(repo), *args],
        check=True,
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


class RestoreGitMtimesTests(unittest.TestCase):
    def test_restores_per_file_commit_mtime_and_ignores_untracked_or_outside_paths(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            _git(repo, "init", "-b", "main")
            (repo / "ios").mkdir()
            (repo / "docs").mkdir()

            file_a = repo / "ios" / "A.swift"
            file_b = repo / "ios" / "B.swift"
            doc = repo / "docs" / "README.md"
            file_a.write_text("let a = 1\n", encoding="utf-8")
            file_b.write_text("let b = 1\n", encoding="utf-8")
            doc.write_text("# Doc\n", encoding="utf-8")
            _git(repo, "add", ".")
            _git(repo, "commit", "-m", "initial", date="1700000000 +0000")

            # Second commit modifies only B.swift.
            file_b.write_text("let b = 2\n", encoding="utf-8")
            _git(repo, "add", "ios/B.swift")
            _git(repo, "commit", "-m", "update B", date="1700003600 +0000")

            # Untracked file inside ios/ and tracked file outside ios/.
            untracked = repo / "ios" / "Untracked.swift"
            untracked.write_text("let u = 1\n", encoding="utf-8")

            # Simulate actions/checkout resetting all mtimes to a recent timestamp.
            checkout_ts = 1750000000
            for path in (file_a, file_b, doc, untracked):
                os.utime(path, (checkout_ts, checkout_ts))

            updated = restore_mtimes(repo, ["ios"])

            self.assertEqual(updated, 2)
            self.assertEqual(int(file_a.stat().st_mtime), 1700000000)
            self.assertEqual(int(file_b.stat().st_mtime), 1700003600)
            self.assertEqual(int(untracked.stat().st_mtime), checkout_ts)
            self.assertEqual(int(doc.stat().st_mtime), checkout_ts)


if __name__ == "__main__":
    unittest.main()

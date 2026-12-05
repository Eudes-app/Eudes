import struct
import tempfile
import unittest
import zlib
from pathlib import Path

from tools import ci_screenshots as mod


def _make_png(width: int, height: int, pixels: list[tuple[int, int, int, int]]) -> bytes:
    """Create a valid 8-bit RGBA PNG without external dependencies."""
    assert len(pixels) == width * height
    raw = bytearray()
    for y in range(height):
        raw.append(0)  # filter type None
        for x in range(width):
            r, g, b, a = pixels[y * width + x]
            raw.extend((r, g, b, a))

    def chunk(tag: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    return (
        mod.PNG_SIGNATURE
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(bytes(raw)))
        + chunk(b"IEND", b"")
    )


class CIScreenshotsTest(unittest.TestCase):
    def test_identical_pngs_report_zero_diff(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            a = Path(tmp) / "a.png"
            b = Path(tmp) / "b.png"
            png = _make_png(10, 10, [(20, 40, 60, 255)] * 100)
            a.write_bytes(png)
            b.write_bytes(png)

            changed, ratio = mod.compare_png_files(a, b)
            self.assertFalse(changed)
            self.assertEqual(ratio, 0.0)

    def test_small_antialiasing_delta_within_tolerance_is_ignored(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            a = Path(tmp) / "a.png"
            b = Path(tmp) / "b.png"
            base = [(100, 100, 100, 255)] * 100
            tweaked = [(101, 100, 99, 255)] * 100  # <= 2 channel tolerance
            a.write_bytes(_make_png(10, 10, base))
            b.write_bytes(_make_png(10, 10, tweaked))

            changed, ratio = mod.compare_png_files(a, b)
            self.assertFalse(changed)
            self.assertEqual(ratio, 0.0)

    def test_visible_change_above_threshold_is_detected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            a = Path(tmp) / "a.png"
            b = Path(tmp) / "b.png"
            base = [(100, 100, 100, 255)] * 100
            edited = list(base)
            edited[0] = (255, 0, 0, 255)
            edited[1] = (255, 0, 0, 255)  # 2% changed > 0.1% threshold
            a.write_bytes(_make_png(10, 10, base))
            b.write_bytes(_make_png(10, 10, edited))

            changed, ratio = mod.compare_png_files(a, b, threshold=0.001)
            self.assertTrue(changed)
            self.assertAlmostEqual(ratio, 0.02, places=4)

    def test_dimension_mismatch_counts_as_full_change(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            a = Path(tmp) / "a.png"
            b = Path(tmp) / "b.png"
            a.write_bytes(_make_png(4, 4, [(0, 0, 0, 255)] * 16))
            b.write_bytes(_make_png(5, 4, [(0, 0, 0, 255)] * 20))

            changed, ratio = mod.compare_png_files(a, b)
            self.assertTrue(changed)
            self.assertEqual(ratio, 1.0)

    def test_compare_directories_classifies_all_states(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp) / "base"
            curr = Path(tmp) / "curr"
            base.mkdir()
            curr.mkdir()

            same = _make_png(10, 10, [(10, 10, 10, 255)] * 100)
            alt = _make_png(10, 10, [(200, 10, 10, 255)] * 100)

            (base / "01-chat-light.png").write_bytes(same)
            (curr / "01-chat-light.png").write_bytes(same)

            (base / "02-settings-dark.png").write_bytes(same)
            (curr / "02-settings-dark.png").write_bytes(alt)

            (curr / "03-new-light.png").write_bytes(same)
            (base / "04-old-light.png").write_bytes(same)

            diffs = mod.compare_directories(base, curr)
            by_name = {d.name: d.status for d in diffs}
            self.assertEqual(
                by_name,
                {
                    "01-chat-light.png": "unchanged",
                    "02-settings-dark.png": "changed",
                    "03-new-light.png": "added",
                    "04-old-light.png": "removed",
                },
            )

    def test_render_pr_comment_shows_only_changed_and_added(self) -> None:
        diffs = [
            mod.ScreenDiff(name="01-chat-light.png", status="unchanged", diff_ratio=0.0),
            mod.ScreenDiff(name="02-settings-dark.png", status="changed", diff_ratio=0.045),
            mod.ScreenDiff(name="03-new-light.png", status="added", diff_ratio=1.0),
        ]
        md = mod.render_pr_comment(
            diffs,
            repo="Eudes-app/Eudes",
            pr_number=103,
            head_sha="abcdef1234567890",
            screenshots_sha="1234567890abcdef",
            run_url="https://github.com/Eudes-app/Eudes/actions/runs/42",
        )
        self.assertTrue(md.startswith(mod.COMMENT_MARKER))
        self.assertIn("`02-settings` (sombre)", md)
        self.assertIn("`03-new` (clair)", md)
        self.assertNotIn("01-chat-light.png", md)
        self.assertIn("https://raw.githubusercontent.com/Eudes-app/Eudes/1234567890abcdef/main/02-settings-dark.png", md)
        self.assertIn("https://raw.githubusercontent.com/Eudes-app/Eudes/1234567890abcdef/pr-103/02-settings-dark.png", md)
        self.assertIn("4.50 %", md)
        self.assertIn("_(nouveau)_", md)
        self.assertIn("https://github.com/Eudes-app/Eudes/actions/runs/42", md)

    def test_render_pr_comment_no_visual_changes(self) -> None:
        diffs = [
            mod.ScreenDiff(name="01-chat-light.png", status="unchanged", diff_ratio=0.0),
            mod.ScreenDiff(name="01-chat-dark.png", status="unchanged", diff_ratio=0.0),
        ]
        md = mod.render_pr_comment(
            diffs,
            repo="Eudes-app/Eudes",
            pr_number=103,
            head_sha="abcdef1234567890",
            screenshots_sha="1234567890abcdef",
        )
        self.assertTrue(md.startswith(mod.COMMENT_MARKER))
        self.assertIn("Aucun changement visuel détecté sur les **2** captures iOS", md)
        self.assertNotIn("<img ", md)

    def test_threshold_is_strict_and_zero_threshold_ignores_zero_ratio(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            a = Path(tmp) / "a.png"
            b = Path(tmp) / "b.png"
            base = [(100, 100, 100, 255)] * 100
            within_tol = [(101, 100, 100, 255)] * 100
            a.write_bytes(_make_png(10, 10, base))
            b.write_bytes(_make_png(10, 10, within_tol))

            changed, ratio = mod.compare_png_files(a, b, threshold=0.0)
            self.assertFalse(changed)
            self.assertEqual(ratio, 0.0)

            one_diff = list(base)
            one_diff[0] = (255, 0, 0, 255)  # 1/100 == 0.01
            b.write_bytes(_make_png(10, 10, one_diff))
            changed_eq, ratio_eq = mod.compare_png_files(a, b, threshold=0.01)
            self.assertFalse(changed_eq)
            self.assertAlmostEqual(ratio_eq, 0.01, places=4)

    def test_corrupted_or_trns_png_uses_conservative_fallback(self) -> None:
        def chunk(tag: bytes, payload: bytes) -> bytes:
            crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
            return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

        with tempfile.TemporaryDirectory() as tmp:
            valid = Path(tmp) / "valid.png"
            bad_idat = Path(tmp) / "bad_idat.png"
            trunc_ihdr = Path(tmp) / "trunc_ihdr.png"
            trns_png = Path(tmp) / "trns.png"

            valid.write_bytes(_make_png(4, 4, [(10, 20, 30, 255)] * 16))
            ihdr = struct.pack(">IIBBBBB", 4, 4, 8, 2, 0, 0, 0)
            bad_idat.write_bytes(
                mod.PNG_SIGNATURE + chunk(b"IHDR", ihdr) + chunk(b"IDAT", b"not-zlib") + chunk(b"IEND", b"")
            )
            trunc_ihdr.write_bytes(mod.PNG_SIGNATURE + struct.pack(">I4s", 13, b"IHDR") + b"\x00\x00")
            trns_png.write_bytes(
                mod.PNG_SIGNATURE
                + chunk(b"IHDR", ihdr)
                + chunk(b"tRNS", struct.pack(">HHH", 10, 20, 30))
                + chunk(b"IDAT", zlib.compress(b"\x00" + b"\x0a\x14\x1e" * 4))
                + chunk(b"IEND", b"")
            )

            for broken in (bad_idat, trunc_ihdr, trns_png):
                with self.assertRaises(mod.PNGDecodeError):
                    mod.decode_png_rgba(broken)
                changed, ratio = mod.compare_png_files(valid, broken)
                self.assertTrue(changed)
                self.assertEqual(ratio, 1.0)

    def test_render_pr_comment_uses_baseline_sha_for_before_url(self) -> None:
        diffs = [
            mod.ScreenDiff(name="02-settings-dark.png", status="changed", diff_ratio=0.05),
        ]
        md = mod.render_pr_comment(
            diffs,
            repo="Eudes-app/Eudes",
            pr_number=104,
            head_sha="abcdef1234567890",
            screenshots_sha="aftersha9999",
            baseline_sha="beforesha1111",
        )
        self.assertIn("https://raw.githubusercontent.com/Eudes-app/Eudes/beforesha1111/main/02-settings-dark.png", md)
        self.assertIn("https://raw.githubusercontent.com/Eudes-app/Eudes/aftersha9999/pr-104/02-settings-dark.png", md)

    def test_sync_screenshots_branch_lifecycle(self) -> None:
        import subprocess

        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            remote = root / "remote.git"
            work = root / "work"
            src = root / "src"
            src.mkdir()
            (src / "01-chat-light.png").write_bytes(_make_png(4, 4, [(10, 20, 30, 255)] * 16))
            (src / "02-settings-dark.png").write_bytes(_make_png(4, 4, [(40, 50, 60, 255)] * 16))

            subprocess.run(["git", "init", "--bare", str(remote)], check=True, capture_output=True)
            subprocess.run(["git", "clone", str(remote), str(work)], check=True, capture_output=True)
            (work / "README.md").write_text("demo\n", encoding="utf-8")
            subprocess.run(["git", "add", "README.md"], cwd=work, check=True, capture_output=True)
            subprocess.run(
                [
                    "git",
                    "-c",
                    "user.name=Test",
                    "-c",
                    "user.email=test@users.noreply.github.com",
                    "commit",
                    "-m",
                    "init",
                ],
                cwd=work,
                check=True,
                capture_output=True,
            )
            subprocess.run(["git", "push", "origin", "HEAD:main"], cwd=work, check=True, capture_output=True)

            # 1. Baseline creation on orphan branch
            sha1 = mod.sync_screenshots_branch(
                repo_root=work,
                branch="ci-screenshots",
                mode="baseline",
                source_dir=src,
            )
            self.assertIsNotNone(sha1)

            # 2. PR partial publish (only 1 changed file)
            sha2 = mod.sync_screenshots_branch(
                repo_root=work,
                branch="ci-screenshots",
                mode="pr",
                pr_number=103,
                source_dir=src,
                only_files=["02-settings-dark.png"],
            )
            self.assertIsNotNone(sha2)
            self.assertNotEqual(sha1, sha2)

            ls_tree = subprocess.run(
                ["git", "ls-tree", "-r", "--name-only", "ci-screenshots"],
                cwd=remote,
                check=True,
                text=True,
                capture_output=True,
            ).stdout.splitlines()
            self.assertEqual(
                sorted(ls_tree),
                [
                    "main/01-chat-light.png",
                    "main/02-settings-dark.png",
                    "pr-103/02-settings-dark.png",
                ],
            )

            # 3. PR cleanup
            sha3 = mod.sync_screenshots_branch(
                repo_root=work,
                branch="ci-screenshots",
                mode="cleanup",
                pr_number=103,
            )
            self.assertIsNotNone(sha3)
            ls_after = subprocess.run(
                ["git", "ls-tree", "-r", "--name-only", "ci-screenshots"],
                cwd=remote,
                check=True,
                text=True,
                capture_output=True,
            ).stdout.splitlines()
            self.assertEqual(
                sorted(ls_after),
                ["main/01-chat-light.png", "main/02-settings-dark.png"],
            )


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Compare iOS simulator screenshots against main and publish PR visual diffs.

Pure standard-library implementation (no Pillow/numpy dependency) so it runs
identically in local tests and on GitHub Actions ubuntu-latest runners.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from dataclasses import asdict, dataclass
from pathlib import Path

COMMENT_MARKER = "<!-- eudes-ci-screenshots -->"
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
DEFAULT_THRESHOLD = 0.001  # 0.1 % des pixels
DEFAULT_CHANNEL_TOLERANCE = 2  # tolérance anti-aliasing (sur 255)


class PNGDecodeError(ValueError):
    """Raised when a PNG file cannot be decoded by the built-in decoder."""


def _paeth_predictor(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png_rgba(path: Path) -> tuple[int, int, bytes]:
    """Decode an 8-bit non-interlaced PNG (RGB, RGBA, Gray, Gray+Alpha) to RGBA bytes."""
    data = path.read_bytes()
    if len(data) < 8 or data[:8] != PNG_SIGNATURE:
        raise PNGDecodeError(f"Invalid PNG signature: {path}")

    pos = 8
    width = height = 0
    bit_depth = color_type = interlace = 0
    idat_parts: list[bytes] = []

    while pos + 8 <= len(data):
        length, chunk_type = struct.unpack(">I4s", data[pos : pos + 8])
        pos += 8
        chunk_data = data[pos : pos + length]
        pos += length + 4  # skip CRC
        if chunk_type == b"IHDR":
            if length != 13 or len(chunk_data) != 13:
                raise PNGDecodeError(f"Malformed IHDR chunk: {path}")
            try:
                width, height, bit_depth, color_type, compression, filter_method, interlace = (
                    struct.unpack(">IIBBBBB", chunk_data)
                )
            except struct.error as exc:
                raise PNGDecodeError(f"Malformed IHDR payload: {path}") from exc
            if compression != 0 or filter_method != 0:
                raise PNGDecodeError(f"Unsupported PNG compression/filter: {path}")
        elif chunk_type == b"tRNS":
            raise PNGDecodeError(f"Unsupported PNG tRNS chunk: {path}")
        elif chunk_type == b"IDAT":
            idat_parts.append(chunk_data)
        elif chunk_type == b"IEND":
            break

    if width <= 0 or height <= 0:
        raise PNGDecodeError(f"Missing IHDR chunk: {path}")
    if bit_depth != 8 or interlace != 0:
        raise PNGDecodeError(
            f"Unsupported PNG format (bit_depth={bit_depth}, interlace={interlace}): {path}"
        )

    channels_by_type = {0: 1, 2: 3, 4: 2, 6: 4}
    if color_type not in channels_by_type:
        raise PNGDecodeError(f"Unsupported PNG color type {color_type}: {path}")
    channels = channels_by_type[color_type]

    try:
        raw = zlib.decompress(b"".join(idat_parts))
    except zlib.error as exc:
        raise PNGDecodeError(f"Failed to decompress PNG IDAT data: {path}") from exc
    stride = width * channels
    expected_len = height * (stride + 1)
    if len(raw) != expected_len:
        raise PNGDecodeError(
            f"Unexpected decompressed PNG size ({len(raw)} != {expected_len}): {path}"
        )

    prev = bytearray(stride)
    out = bytearray(width * height * 4)
    out_pos = 0
    raw_pos = 0

    for _ in range(height):
        filter_type = raw[raw_pos]
        raw_pos += 1
        row = bytearray(raw[raw_pos : raw_pos + stride])
        raw_pos += stride

        if filter_type == 0:
            pass
        elif filter_type == 1:
            for i in range(channels, stride):
                row[i] = (row[i] + row[i - channels]) & 0xFF
        elif filter_type == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif filter_type == 3:
            for i in range(stride):
                left = row[i - channels] if i >= channels else 0
                row[i] = (row[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif filter_type == 4:
            for i in range(stride):
                left = row[i - channels] if i >= channels else 0
                up = prev[i]
                up_left = prev[i - channels] if i >= channels else 0
                row[i] = (row[i] + _paeth_predictor(left, up, up_left)) & 0xFF
        else:
            raise PNGDecodeError(f"Unknown PNG filter {filter_type}: {path}")

        if channels == 4:
            out[out_pos : out_pos + width * 4] = row
            out_pos += width * 4
        elif channels == 3:
            for i in range(0, stride, 3):
                out[out_pos] = row[i]
                out[out_pos + 1] = row[i + 1]
                out[out_pos + 2] = row[i + 2]
                out[out_pos + 3] = 255
                out_pos += 4
        elif channels == 2:
            for i in range(0, stride, 2):
                v = row[i]
                out[out_pos] = v
                out[out_pos + 1] = v
                out[out_pos + 2] = v
                out[out_pos + 3] = row[i + 1]
                out_pos += 4
        else:
            for i in range(stride):
                v = row[i]
                out[out_pos] = v
                out[out_pos + 1] = v
                out[out_pos + 2] = v
                out[out_pos + 3] = 255
                out_pos += 4

        prev = row

    return width, height, bytes(out)


def _sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


@dataclass
class ScreenDiff:
    name: str
    status: str  # "changed" | "added" | "removed" | "unchanged"
    diff_ratio: float


def compare_png_files(
    before: Path,
    after: Path,
    threshold: float = DEFAULT_THRESHOLD,
    channel_tolerance: int = DEFAULT_CHANNEL_TOLERANCE,
) -> tuple[bool, float]:
    """Return (changed, diff_ratio) comparing two PNG files."""
    if _sha256(before) == _sha256(after):
        return False, 0.0

    try:
        w1, h1, px1 = decode_png_rgba(before)
        w2, h2, px2 = decode_png_rgba(after)
    except PNGDecodeError:
        # Fallback conservateur : fichiers différents mais non décodables.
        return True, 1.0

    if (w1, h1) != (w2, h2):
        return True, 1.0

    total_pixels = w1 * h1
    if total_pixels == 0:
        return False, 0.0

    diff_pixels = 0
    mv1 = memoryview(px1)
    mv2 = memoryview(px2)
    tol = channel_tolerance
    for idx in range(0, total_pixels * 4, 4):
        if (
            abs(mv1[idx] - mv2[idx]) > tol
            or abs(mv1[idx + 1] - mv2[idx + 1]) > tol
            or abs(mv1[idx + 2] - mv2[idx + 2]) > tol
            or abs(mv1[idx + 3] - mv2[idx + 3]) > tol
        ):
            diff_pixels += 1

    ratio = diff_pixels / total_pixels
    return ratio > threshold, ratio


def compare_directories(
    baseline_dir: Path | None,
    current_dir: Path,
    threshold: float = DEFAULT_THRESHOLD,
    channel_tolerance: int = DEFAULT_CHANNEL_TOLERANCE,
) -> list[ScreenDiff]:
    """Compare all PNG files between baseline_dir and current_dir."""
    baseline_files = (
        {p.name: p for p in sorted(baseline_dir.glob("*.png"))}
        if baseline_dir and baseline_dir.is_dir()
        else {}
    )
    current_files = (
        {p.name: p for p in sorted(current_dir.glob("*.png"))}
        if current_dir.is_dir()
        else {}
    )

    results: list[ScreenDiff] = []
    for name in sorted(set(baseline_files) | set(current_files)):
        in_base = name in baseline_files
        in_curr = name in current_files
        if in_curr and not in_base:
            results.append(ScreenDiff(name=name, status="added", diff_ratio=1.0))
        elif in_base and not in_curr:
            results.append(ScreenDiff(name=name, status="removed", diff_ratio=1.0))
        else:
            changed, ratio = compare_png_files(
                baseline_files[name],
                current_files[name],
                threshold=threshold,
                channel_tolerance=channel_tolerance,
            )
            results.append(
                ScreenDiff(
                    name=name,
                    status="changed" if changed else "unchanged",
                    diff_ratio=round(ratio, 6),
                )
            )
    return results


def human_screen_label(filename: str) -> str:
    stem = filename[:-4] if filename.endswith(".png") else filename
    theme = ""
    if stem.endswith("-light"):
        stem = stem[: -len("-light")]
        theme = " (clair)"
    elif stem.endswith("-dark"):
        stem = stem[: -len("-dark")]
        theme = " (sombre)"
    return f"`{stem}`{theme}"


def render_pr_comment(
    diffs: list[ScreenDiff],
    *,
    repo: str,
    pr_number: int,
    head_sha: str,
    screenshots_sha: str,
    baseline_sha: str | None = None,
    run_url: str | None = None,
    threshold: float = DEFAULT_THRESHOLD,
) -> str:
    """Build the Markdown comment posted/updated on a pull request."""
    short_head = head_sha[:7] if head_sha else "inconnu"
    changed = [d for d in diffs if d.status == "changed"]
    added = [d for d in diffs if d.status == "added"]
    removed = [d for d in diffs if d.status == "removed"]
    unchanged = [d for d in diffs if d.status == "unchanged"]
    threshold_pct = f"{threshold * 100:.2f}".rstrip("0").rstrip(".")

    lines: list[str] = [COMMENT_MARKER, "### Captures d'écran iOS", ""]

    if not diffs:
        lines.append(f"Aucune capture d'écran générée pour le commit `{short_head}`.")
    elif not changed and not added and not removed:
        lines.append(
            f"Aucun changement visuel détecté sur les **{len(unchanged)}** captures iOS "
            f"(seuil `{threshold_pct} %`, commit `{short_head}`)."
        )
    else:
        parts: list[str] = []
        if changed:
            parts.append(f"**{len(changed)}** modifié(s)")
        if added:
            parts.append(f"**{len(added)}** nouveau(x)")
        if removed:
            parts.append(f"**{len(removed)}** supprimé(s)")
        if unchanged:
            parts.append(f"{len(unchanged)} inchangé(s)")
        lines.append(
            f"{', '.join(parts)} · seuil `{threshold_pct} %` · commit `{short_head}`"
        )
        lines.append("")

        after_raw_base = f"https://raw.githubusercontent.com/{repo}/{screenshots_sha}"
        before_raw_base = f"https://raw.githubusercontent.com/{repo}/{baseline_sha or screenshots_sha}"
        visual_items = changed + added
        if visual_items:
            lines.append("| Écran | Avant (`main`) | Après (PR) | Diff |")
            lines.append("| :--- | :---: | :---: | ---: |")
            for item in visual_items:
                after_url = f"{after_raw_base}/pr-{pr_number}/{item.name}"
                after_cell = f'<img src="{after_url}" width="240" alt="{item.name} (PR)" />'
                if item.status == "added":
                    before_cell = "_(nouveau)_"
                    diff_cell = "nouveau"
                else:
                    before_url = f"{before_raw_base}/main/{item.name}"
                    before_cell = (
                        f'<img src="{before_url}" width="240" alt="{item.name} (main)" />'
                    )
                    diff_cell = f"{item.diff_ratio * 100:.2f} %"
                lines.append(
                    f"| {human_screen_label(item.name)} | {before_cell} | {after_cell} | {diff_cell} |"
                )
            lines.append("")

        if removed:
            lines.append("**Écrans supprimés :** " + ", ".join(human_screen_label(r.name) for r in removed))
            lines.append("")

    if run_url:
        lines.append(
            f"Le pack complet des captures reste téléchargeable dans les artefacts du [run CI]({run_url})."
        )

    return "\n".join(lines).rstrip() + "\n"


def _run_git(args: list[str], cwd: Path, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args],
        cwd=str(cwd),
        check=check,
        text=True,
        capture_output=True,
    )


def _prepare_branch_worktree(repo_root: Path, branch: str, work_dir: Path) -> bool:
    """Checkout `branch` from origin into work_dir, or create an orphan branch.

    Returns True if the branch already existed remotely.
    """
    fetch = _run_git(["fetch", "origin", branch], cwd=repo_root, check=False)
    existed = fetch.returncode == 0
    if existed:
        _run_git(["worktree", "add", "--detach", str(work_dir), "FETCH_HEAD"], cwd=repo_root)
        _run_git(["checkout", "-B", branch], cwd=work_dir)
    else:
        _run_git(["worktree", "add", "--orphan", "-b", branch, str(work_dir)], cwd=repo_root)
    return existed


def sync_screenshots_branch(
    *,
    repo_root: Path,
    branch: str,
    mode: str,
    source_dir: Path | None = None,
    pr_number: int | None = None,
    only_files: list[str] | None = None,
    push: bool = True,
) -> str | None:
    """Update the orphan `ci-screenshots` branch and return its HEAD SHA (or None if no change)."""
    if mode in {"pr", "cleanup"} and pr_number is None:
        raise ValueError(f"--pr is required for mode '{mode}'")
    if mode in {"pr", "baseline"} and source_dir is None:
        raise ValueError(f"--source is required for mode '{mode}'")

    target_subdir = "main" if mode == "baseline" else f"pr-{pr_number}"

    for attempt in range(3):
        with tempfile.TemporaryDirectory(prefix="eudes-ci-screenshots-") as tmp:
            work_dir = Path(tmp) / "tree"
            try:
                existed = _prepare_branch_worktree(repo_root, branch, work_dir)
                target = work_dir / target_subdir

                if mode == "cleanup":
                    if not target.exists():
                        return _run_git(["rev-parse", "HEAD"], cwd=work_dir).stdout.strip() if existed else None
                    shutil.rmtree(target)
                    commit_message = f"chore(ci): nettoyer captures PR #{pr_number}"
                else:
                    if target.exists():
                        shutil.rmtree(target)
                    files_to_copy = (
                        [source_dir / name for name in only_files]
                        if only_files is not None
                        else sorted(source_dir.glob("*.png"))
                    )
                    if files_to_copy:
                        target.mkdir(parents=True, exist_ok=True)
                        for src in files_to_copy:
                            if src.is_file():
                                shutil.copy2(src, target / src.name)
                    if mode == "baseline":
                        commit_message = "chore(ci): mettre a jour captures de reference main"
                    else:
                        commit_message = f"chore(ci): publier captures PR #{pr_number}"

                _run_git(["add", "-A"], cwd=work_dir)
                status = _run_git(["status", "--porcelain"], cwd=work_dir).stdout.strip()
                if not status:
                    if not existed:
                        return None
                    return _run_git(["rev-parse", "HEAD"], cwd=work_dir).stdout.strip()

                _run_git(
                    [
                        "-c",
                        "user.name=github-actions[bot]",
                        "-c",
                        "user.email=41898282+github-actions[bot]@users.noreply.github.com",
                        "commit",
                        "--no-verify",
                        "-m",
                        commit_message,
                    ],
                    cwd=work_dir,
                )
                head_sha = _run_git(["rev-parse", "HEAD"], cwd=work_dir).stdout.strip()
                if push:
                    push_res = _run_git(
                        ["push", "origin", f"HEAD:refs/heads/{branch}"],
                        cwd=work_dir,
                        check=False,
                    )
                    if push_res.returncode != 0:
                        if attempt < 2:
                            continue
                        raise RuntimeError(f"git push failed: {push_res.stderr}")
                return head_sha
            finally:
                _run_git(["worktree", "remove", "--force", str(work_dir)], cwd=repo_root, check=False)
                _run_git(["worktree", "prune"], cwd=repo_root, check=False)
    return None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Compare and publish iOS CI screenshots.")
    subparsers = parser.add_subparsers(dest="command", required=True)

    diff_p = subparsers.add_parser("diff", help="Compare baseline and current screenshots.")
    diff_p.add_argument("--baseline", type=Path, default=None)
    diff_p.add_argument("--current", type=Path, required=True)
    diff_p.add_argument("--threshold", type=float, default=DEFAULT_THRESHOLD)
    diff_p.add_argument("--channel-tolerance", type=int, default=DEFAULT_CHANNEL_TOLERANCE)
    diff_p.add_argument("--json-out", type=Path, default=None)
    diff_p.add_argument("--markdown-out", type=Path, default=None)
    diff_p.add_argument("--repo", default="")
    diff_p.add_argument("--pr", type=int, default=0)
    diff_p.add_argument("--head-sha", default="")
    diff_p.add_argument("--screenshots-sha", default="")
    diff_p.add_argument("--baseline-sha", default="")
    diff_p.add_argument("--run-url", default=None)

    sync_p = subparsers.add_parser("sync-branch", help="Update the orphan screenshots branch.")
    sync_p.add_argument("--repo-root", type=Path, default=Path("."))
    sync_p.add_argument("--branch", default="ci-screenshots")
    sync_p.add_argument("--mode", choices=["pr", "baseline", "cleanup"], required=True)
    sync_p.add_argument("--source", type=Path, default=None)
    sync_p.add_argument("--pr", type=int, default=None)
    sync_p.add_argument("--diff-json", type=Path, default=None)
    sync_p.add_argument("--no-push", action="store_true")

    args = parser.parse_args(argv)

    if args.command == "diff":
        diffs = compare_directories(
            args.baseline,
            args.current,
            threshold=args.threshold,
            channel_tolerance=args.channel_tolerance,
        )
        payload = {
            "threshold": args.threshold,
            "screens": [asdict(d) for d in diffs],
            "changed_or_added": [d.name for d in diffs if d.status in {"changed", "added"}],
            "has_visual_changes": any(d.status != "unchanged" for d in diffs),
        }
        if args.json_out:
            args.json_out.parent.mkdir(parents=True, exist_ok=True)
            args.json_out.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
        if args.markdown_out:
            markdown = render_pr_comment(
                diffs,
                repo=args.repo,
                pr_number=args.pr,
                head_sha=args.head_sha,
                screenshots_sha=args.screenshots_sha,
                baseline_sha=args.baseline_sha or None,
                run_url=args.run_url,
                threshold=args.threshold,
            )
            args.markdown_out.parent.mkdir(parents=True, exist_ok=True)
            args.markdown_out.write_text(markdown, encoding="utf-8")
        print(json.dumps(payload))
        return 0

    if args.command == "sync-branch":
        only_files: list[str] | None = None
        if args.diff_json and args.diff_json.is_file():
            report = json.loads(args.diff_json.read_text(encoding="utf-8"))
            only_files = list(report.get("changed_or_added", []))
        sha = sync_screenshots_branch(
            repo_root=args.repo_root.resolve(),
            branch=args.branch,
            mode=args.mode,
            source_dir=args.source.resolve() if args.source else None,
            pr_number=args.pr,
            only_files=only_files,
            push=not args.no_push,
        )
        if sha:
            print(sha)
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())

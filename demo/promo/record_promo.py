"""Deterministically render demo/promo/index.html into HD MP4 + Hero GIF.

Uses Playwright Chromium + pure time-stepped window.renderAt(t) piped directly
into FFmpeg stdin (zero dropped frames, zero temp frame clutter).

Outputs:
  - dist/win-dev-ops-promo.mp4   (1280x720, 30fps, H.264 High, faststart)
  - assets/demo.gif              (10s triage and Java highlights, 720x405, 7fps)
  - Optional --keyframes <dir>   (5 representative PNG keyframes for visual QA)
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from pathlib import Path

from playwright.sync_api import sync_playwright

REPO_ROOT = Path(__file__).resolve().parent.parent.parent
HTML_PATH = Path(__file__).resolve().parent / "index.html"
OUT_MP4 = REPO_ROOT / "dist" / "win-dev-ops-promo.mp4"
OUT_GIF = REPO_ROOT / "assets" / "demo.gif"

WIDTH = 1280
HEIGHT = 720
DURATION_SEC = 28.0
FPS = 30


def launch_browser(p):
    """Launch headless Chromium: Playwright bundled first, then system Chrome / Edge."""
    try:
        return p.chromium.launch(headless=True)
    except Exception:
        pass
    for ch in ("chrome", "msedge"):
        try:
            print(f"Using system browser channel: {ch}")
            return p.chromium.launch(headless=True, channel=ch)
        except Exception:
            continue
    raise RuntimeError("No Chromium/Chrome/Edge browser available for Playwright.")


def render_video(keyframes_dir: Path | None = None) -> None:
    OUT_MP4.parent.mkdir(parents=True, exist_ok=True)
    OUT_GIF.parent.mkdir(parents=True, exist_ok=True)
    if keyframes_dir:
        keyframes_dir.mkdir(parents=True, exist_ok=True)

    total_frames = int(DURATION_SEC * FPS)
    keyframe_times = {
        int(2.5 * FPS): "act1_pain.png",
        int(8.0 * FPS): "act2_triage.png",
        int(14.5 * FPS): "act3_safety.png",
        int(19.5 * FPS): "act4_proof.png",
        int(26.0 * FPS): "act5_finale.png",
    }

    ffmpeg_cmd = [
        "ffmpeg",
        "-y",
        "-loglevel", "error",
        "-f", "image2pipe",
        "-vcodec", "png",
        "-framerate", str(FPS),
        "-i", "-",
        "-c:v", "libx264",
        "-preset", "slow",
        "-crf", "18",
        "-pix_fmt", "yuv420p",
        "-movflags", "+faststart",
        str(OUT_MP4),
    ]

    print(f"Rendering {total_frames} frames ({DURATION_SEC}s @ {FPS}fps, {WIDTH}x{HEIGHT})...")
    proc = subprocess.Popen(
        ffmpeg_cmd,
        stdin=subprocess.PIPE,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
    )

    try:
        with sync_playwright() as p:
            browser = launch_browser(p)
            page = browser.new_page(viewport={"width": WIDTH, "height": HEIGHT}, device_scale_factor=1)
            page.goto(HTML_PATH.as_uri(), wait_until="load")

            for f in range(total_frames):
                t = f / FPS
                page.evaluate(f"window.renderAt({t:.4f})")
                png_bytes = page.screenshot(type="png")
                assert proc.stdin is not None
                proc.stdin.write(png_bytes)

                if keyframes_dir and f in keyframe_times:
                    (keyframes_dir / keyframe_times[f]).write_bytes(png_bytes)

                if (f + 1) % 120 == 0 or f == total_frames - 1:
                    print(f"  progress: {f + 1}/{total_frames} frames ({t:.1f}s)")

            browser.close()
    finally:
        if proc.stdin:
            proc.stdin.close()

    stderr = proc.stderr.read().decode("utf-8", errors="replace") if proc.stderr else ""
    rc = proc.wait()
    if rc != 0:
        raise RuntimeError(f"FFmpeg MP4 encode failed (rc={rc}):\n{stderr}")

    mp4_kb = OUT_MP4.stat().st_size / 1024.0
    print(f"[OK] MP4 created: {OUT_MP4} ({mp4_kb:.1f} KB)")

    # Cut the triage reveal and Java recovery from the master for the README loop.
    gif_filters = (
        "[0:v]trim=start=6.1:end=11.6,setpts=PTS-STARTPTS[triage];"
        "[0:v]trim=start=16.7:end=21.2,setpts=PTS-STARTPTS[proof];"
        "[triage][proof]concat=n=2:v=1:a=0,fps=7,scale=720:-1:flags=lanczos,"
        "split[frames][palette_src];"
        "[palette_src]palettegen=max_colors=96:stats_mode=diff[palette];"
        "[frames][palette]paletteuse=dither=none:diff_mode=rectangle[gif]"
    )
    subprocess.run(
        [
            "ffmpeg", "-y", "-loglevel", "error", "-i", str(OUT_MP4),
            "-filter_complex", gif_filters,
            "-map", "[gif]", "-loop", "0",
            str(OUT_GIF),
        ],
        check=True,
    )

    gif_kb = OUT_GIF.stat().st_size / 1024.0
    print(f"[OK] Hero GIF created: {OUT_GIF} ({gif_kb:.1f} KB)", flush=True)


def main() -> None:
    parser = argparse.ArgumentParser(description="Render win-dev-ops promo MP4 + Hero GIF.")
    parser.add_argument("--keyframes", type=Path, default=None, help="Optional dir to dump 5 act PNGs.")
    args = parser.parse_args()
    render_video(args.keyframes)


if __name__ == "__main__":
    main()

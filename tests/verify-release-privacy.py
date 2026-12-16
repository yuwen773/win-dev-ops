"""Scan the installable plugin tree. Findings contain locations only."""

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile


ROOTS = (".claude-plugin", ".codex-plugin", "assets", "rules", "skills", "scripts", "desktop/src", "tests", "demo", "site")
FILES = ("plugin.json", "README.md", "README.en.md", "CHANGELOG.md", "LICENSE", "sync-manifest.json")
IMAGES = {".gif", ".png", ".jpg", ".jpeg", ".bmp", ".webp", ".tif", ".tiff"}
SIGNATURE = re.compile(
    r"(?i)[A-Z]:[\\/]+Users[\\/]+(?!DevUser\b|Example\b|Public\b|<)[\w.-]+"
    r"|[A-Z]:[\\/]programe\b"
    r"|\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{22,}|sk-[A-Za-z0-9_-]{20,})"
    r"|-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----"
)


def payload_files(root):
    for name in ROOTS:
        directory = root / name
        if directory.is_dir():
            yield from (path for path in sorted(directory.rglob("*")) if path.is_file())
    for name in FILES:
        path = root / name
        if path.is_file():
            yield path


def print_match(location, content):
    found = False
    for number, line in enumerate(content.splitlines(), 1):
        if SIGNATURE.search(line):
            print(f"[BLOCK] possible private data in {location}:{number}")
            found = True
    return found


def run_ocr(image, tesseract, ffmpeg, languages, location):
    with tempfile.TemporaryDirectory(prefix="win-dev-ops-ocr-") as scratch:
        if image.suffix.lower() == ".gif":
            subprocess.run(
                [
                    ffmpeg, "-nostdin", "-v", "error", "-i", str(image),
                    "-vf", "mpdecimate", "-fps_mode", "vfr", str(Path(scratch) / "%06d.png"),
                ],
                check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            frames = sorted(Path(scratch).glob("*.png"))
        else:
            frames = [image]
        if not frames:
            raise ValueError("No image frames")
        found = False
        for index, frame in enumerate(frames, 1):
            output = subprocess.run(
                [tesseract, str(frame), "stdout", "-l", languages, "--psm", "11"],
                check=True, capture_output=True, encoding="utf-8", errors="replace",
            )
            found |= print_match(f"{location} frame {index}", output.stdout)
        return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("--require-image-ocr", action="store_true")
    options = parser.parse_args()
    files = list(payload_files(options.root))
    if not files or not (options.root / "plugin.json").is_file():
        print("[BLOCK] package root is incomplete")
        return 1
    tesseract = shutil.which("tesseract")
    ffmpeg = shutil.which("ffmpeg")
    languages = os.getenv("WIN_DEV_OPS_OCR_LANGUAGES", "eng")
    raster_count = 0
    ocr_count = 0
    found = False
    for path in files:
        location = path.relative_to(options.root).as_posix()
        try:
            data = path.read_bytes()
            sample = data[:2048]
            is_utf16 = sample.startswith((b"\xff\xfe", b"\xfe\xff"))
            if is_utf16 or b"\x00" not in sample:
                encoding = "utf-16" if is_utf16 else "utf-8-sig"
                found |= print_match(location, data.decode(encoding, errors="replace"))
            elif SIGNATURE.search(data.decode("utf-8", errors="ignore")):
                print(f"[BLOCK] possible private data in binary content at {location}")
                found = True
            if path.suffix.lower() in IMAGES:
                raster_count += 1
                if tesseract and (ffmpeg or path.suffix.lower() != ".gif"):
                    found |= run_ocr(path, tesseract, ffmpeg, languages, location)
                    ocr_count += 1
        except (OSError, ValueError, subprocess.SubprocessError):
            print(f"[BLOCK] unable to scan {location}")
            found = True
    if ocr_count != raster_count:
        status = "BLOCK" if options.require_image_ocr else "INCOMPLETE"
        print(f"[{status}] image OCR covered {ocr_count}/{raster_count}; requires Tesseract and FFmpeg")
        found |= options.require_image_ocr
    print(f"Scanned {len(files)} installable files; image OCR {ocr_count}/{raster_count}.")
    return int(found)


if __name__ == "__main__":
    raise SystemExit(main())

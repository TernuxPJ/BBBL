#!/usr/bin/env python3
"""Download the complete Apple emoji PNG set from emoji-datasource-apple and AppleColorEmoji.ttf for native TextField emoji rendering."""
import io
import json
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP_DST = ROOT / "assets" / "emojis" / "apple"
PAGES_DST = ROOT / "pages" / "assets" / "emojis" / "apple"
FONTS_DST = ROOT / "assets" / "fonts" / "AppleColorEmoji.ttf"
META_URL = "https://registry.npmjs.org/emoji-datasource-apple/latest"
EMOJI_TTF_URLS = [
    "https://github.com/samuelngs/apple-emoji-linux/releases/latest/download/AppleColorEmoji.ttf",
]


def download_apple_emoji_ttf() -> None:
    FONTS_DST.parent.mkdir(parents=True, exist_ok=True)
    for url in EMOJI_TTF_URLS:
        try:
            print(f"Downloading AppleColorEmoji.ttf from {url} ...")
            req = urllib.request.Request(url, headers={"User-Agent": "BBBL-CI/1.0"})
            with urllib.request.urlopen(req, timeout=180) as resp:
                raw = resp.read()
            if len(raw) > 1_000_000 and raw[:4] in (b"\x00\x01\x00\x00", b"OTTO", b"true", b"ttcf"):
                FONTS_DST.write_bytes(raw)
                print(f"Bundled AppleColorEmoji.ttf ({len(raw) / (1024 * 1024):.1f} MB) -> {FONTS_DST}")
                return
            print(f"Skipped invalid font payload from {url} ({len(raw)} bytes)")
        except Exception as exc:
            print(f"Warning: could not fetch AppleColorEmoji.ttf from {url}: {exc}")
    print("Continuing without AppleColorEmoji.ttf (PNG emojis + system fallback remain active).")


def main() -> int:
    print(f"Fetching package metadata from {META_URL} ...")
    with urllib.request.urlopen(META_URL, timeout=30) as resp:
        meta = json.loads(resp.read().decode("utf-8"))

    tarball_url = meta["dist"]["tarball"]
    version = meta.get("version", "latest")
    print(f"Downloading emoji-datasource-apple@{version} ({tarball_url}) ...")

    with urllib.request.urlopen(tarball_url, timeout=180) as resp:
        data = resp.read()

    APP_DST.mkdir(parents=True, exist_ok=True)
    PAGES_DST.mkdir(parents=True, exist_ok=True)

    count = 0
    prefix = "package/img/apple/64/"
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as tf:
        for member in tf.getmembers():
            if not member.isfile() or not member.name.startswith(prefix) or not member.name.endswith(".png"):
                continue
            fname = Path(member.name).name.lower()
            raw = tf.extractfile(member).read()
            (APP_DST / fname).write_bytes(raw)
            (PAGES_DST / fname).write_bytes(raw)
            count += 1

    print(f"Done! Extracted {count} Apple emoji PNGs into:")
    print(f"  - {APP_DST}")
    print(f"  - {PAGES_DST}")

    download_apple_emoji_ttf()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

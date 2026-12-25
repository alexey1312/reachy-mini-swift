#!/usr/bin/env python3
"""Renders the sticker scenes to WebM: `mise run stickers:animate -- [name …]`.

VP9 with alpha, 512 x 512, 30 fps, no sound, as Telegram's video stickers want it.
`Scripts/build-stickers.py` makes the iMessage catalogue from the same files.
"""

import subprocess
import sys
import tempfile
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import rig
from characters import CHARACTERS
from scenes import SCENES

TELEGRAM_BYTES = 256_000
MARGIN = 4


def encode(frames: Path, target: Path) -> int:
    """The best quality that fits under Telegram's limit. Answers the CRF it took."""
    for crf in range(28, 60, 4):
        subprocess.run(
            ["ffmpeg", "-y", "-hide_banner", "-loglevel", "error", "-framerate", str(rig.FPS),
             "-i", frames / "f%03d.png", "-c:v", "libvpx-vp9", "-pix_fmt", "yuva420p",
             "-b:v", "0", "-crf", str(crf), "-auto-alt-ref", "0", "-an", target], check=True)
        if target.stat().st_size <= TELEGRAM_BYTES:
            return crf
    raise SystemExit(f"{target.name}: {target.stat().st_size} bytes at CRF {crf}, "
                     f"over Telegram's {TELEGRAM_BYTES}")


def build(name: str) -> str:
    frames = rig.render(CHARACTERS[name], SCENES[name])
    for index, frame in enumerate(frames):
        left, top, right, bottom = frame.getchannel("A").getbbox()
        if min(left, top, rig.SIZE - right, rig.SIZE - bottom) < MARGIN:
            raise SystemExit(f"{name}: frame {index} is under {MARGIN} px from the edge")
    target = Path(__file__).resolve().parent / f"{name}.webm"
    with tempfile.TemporaryDirectory() as folder:
        for index, frame in enumerate(frames):
            frame.save(Path(folder) / f"f{index:03d}.png", compress_level=1)
        crf = encode(Path(folder), target)
    return f"{name:14} {target.stat().st_size:7} B  CRF {crf}  {len(frames) / rig.FPS:.1f} s"


def main() -> None:
    names = sys.argv[1:] or list(CHARACTERS)
    unknown = [name for name in names if name not in CHARACTERS]
    if unknown:
        raise SystemExit(f"no such character: {', '.join(unknown)}")
    with ProcessPoolExecutor(max_workers=6) as pool:
        for line in pool.map(build, names):
            print(line)


if __name__ == "__main__":
    main()

"""Writes the sticker frames that the App Store artboards name.

An artboard asks for frame N of a sticker as `stickers/<name>-NN.png`.
The reactions and the New Year greetings have no still, so an artboard shows a
frame of the shipped animation. It cannot show the animation itself: WKWebView
plays an APNG, and the capture would then depend on the moment that it is taken.

Usage: python Scripts/sticker-frames.py <artboard-dir>
"""

import re
import sys
from pathlib import Path

from PIL import Image

PACK = Path("Apps/ReachyStickers/Resources/Stickers.xcassets/ReachyMini.stickerpack")


def main(board_dir: Path) -> None:
    wanted = set()
    for board in board_dir.glob("*.html"):
        wanted.update(re.findall(r"stickers/([a-z-]+)-(\d\d)\.png", board.read_text()))
    for name, frame in sorted(wanted):
        with Image.open(PACK / f"{name}.sticker" / f"{name}.png") as sticker:
            sticker.seek(int(frame))
            sticker.convert("RGBA").save(board_dir / "stickers" / f"{name}-{frame}.png")
    print(f"{len(wanted)} sticker frames")


if __name__ == "__main__":
    main(Path(sys.argv[1]))

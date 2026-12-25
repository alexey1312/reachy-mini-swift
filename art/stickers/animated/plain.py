"""Reachy without a costume: the face of the app icon, with the contour of the pack.

The sixteen characters are cut from Pollen's artwork. This one is drawn here, from the
shapes of `Scripts/render-app-icon/Geometry.swift`. Its antennas are longer than on the
icon, because each reply is a gesture of the antennas: they have to reach each other for
the cross of "no" and around the heart of "hug".
"""

from __future__ import annotations

import math

from characters import Character
from PIL import Image, ImageDraw
from rig import INK, K, WORK, Antenna, Point

UNIT = 2 * K                            # drawn at twice the composition scale, then reduced

HEAD, CORNER = (94, 184, 418, 412), 70
LENSES = ((180, 302), (332, 302))
DARK, LENS_RIM, WHITE = (29, 29, 31, 255), (85, 86, 92, 255), (252, 252, 252, 255)
ANTENNA_LENGTH, ANTENNA_LEAN = 178, 15
THIN, THICK, THICK_FROM = 14, 20, 0.64  # the rod, and its upper part


def _disc(draw: ImageDraw.ImageDraw, centre: Point, radius: float, fill) -> None:
    x, y = centre
    draw.ellipse([(x - radius) * UNIT, (y - radius) * UNIT,
                  (x + radius) * UNIT, (y + radius) * UNIT], fill=fill)


def layers() -> dict[str, Image.Image]:
    """The head and the lenses. The lenses are a layer of their own, so the face can look around."""
    head, lenses = (Image.new("RGBA", (2 * WORK, 2 * WORK)) for _ in range(2))
    ImageDraw.Draw(head).rounded_rectangle([side * UNIT for side in HEAD], CORNER * UNIT,
                                           fill=WHITE, outline=INK, width=7 * UNIT)
    draw = ImageDraw.Draw(lenses)
    for centre in LENSES:
        _disc(draw, centre, 52, LENS_RIM)
    (left, y), (right, _) = LENSES
    draw.rectangle([left * UNIT, (y - 8.5) * UNIT, right * UNIT, (y + 8.5) * UNIT], fill=DARK)
    for x, y in LENSES:
        _disc(draw, (x, y), 44, DARK)
        _disc(draw, (x - 19, y - 19), 13.5, (255, 255, 255, 255))
    return {name: image.resize((WORK, WORK), Image.LANCZOS)
            for name, image in (("head", head), ("lenses", lenses))}


def rod(draw, root: Point, angle: float, bend: float, length: float, thick: float) -> Point:
    """The antenna of the icon: a round rod with a thicker upper part. It bends like the others."""
    points, (x, y), steps = [], root, 192
    for step in range(steps + 1):
        points.append((x * UNIT, y * UNIT))
        lean = math.radians(angle + bend * (step / steps) ** 1.3)
        x -= math.sin(lean) * length / steps
        y -= math.cos(lean) * length / steps
    for part, width in ((points, THIN), (points[round(steps * THICK_FROM):], THICK)):
        radius = width * thick * UNIT / 2
        for px, py in part:
            draw.ellipse([px - radius, py - radius, px + radius, py + radius], fill=DARK)
    return points[-1][0] / UNIT, points[-1][1] / UNIT


def _antenna(side: int) -> Antenna:
    root = (256 + side * 89, 208)
    lean = math.radians(ANTENNA_LEAN)
    return Antenna(root, (root[0] + side * ANTENNA_LENGTH * math.sin(lean),
                          root[1] - ANTENNA_LENGTH * math.cos(lean)))


def reaction(name: str) -> Character:
    left, top, right, bottom = HEAD
    return Character(
        name,
        cuts={          # nothing is cut here: a layer turns about the middle of its polygon
            "head": [[(left, top), (right, top), (right, bottom), (left, bottom)]],
            "lenses": [[(128, 250), (384, 250), (384, 354), (128, 354)]],
        },
        antennas=(_antenna(-1), _antenna(1)),
        order=("behind", "antennas", "head", "lenses"),
        scale=0.85, reach=1.0, ground=(256, 450), drawing=layers, rod=rod)

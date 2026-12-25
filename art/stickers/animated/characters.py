"""Where each character is cut, in pixels of its 512 px still.

`cuts` are taken in order: a pixel belongs to the first layer that claims it. An edge
that meets no other layer can be generous, because outside the ink there is nothing to
take; an edge along another layer or an antenna is exact.
"""

from __future__ import annotations

from dataclasses import dataclass, field

from rig import Antenna, Point

DEFAULT_ORDER = ("behind", "antennas", "head", "hat")


@dataclass(frozen=True)
class Character:
    name: str
    cuts: dict[str, list[list[Point]]]
    antennas: tuple[Antenna, Antenna]
    top: list[Point] | None = None      # the shell under the hat, left to right
    order: tuple[str, ...] = DEFAULT_ORDER
    keep: list[Point] | None = None     # head ink that the seam would eat
    patches: dict[str, list[tuple[list[Point], tuple]]] = field(default_factory=dict)
    seam: int = 4                       # head ink dropped along a layer above it, work px
    scale: float = 0.72
    reach: float = 0.92                 # antenna length against the still
    ground: Point = (256, 478)
    frames: int = 66

    def _box(self, layer: str):
        xs, ys = zip(*(point for polygon in self.cuts[layer] for point in polygon))
        return min(xs), min(ys), max(xs), max(ys)

    def middle(self, layer: str) -> Point:
        left, top, right, bottom = self._box(layer)
        return (left + right) / 2, (top + bottom) / 2

    @property
    def neck(self) -> Point:
        left, _, right, bottom = self._box("head")
        return (left + right) / 2, bottom


CHARACTERS = {
    character.name: character
    for character in (
        Character(
            "jazzman",
            cuts={
                "hat": [[(59, 344), (64, 331), (124, 315), (142, 311), (146, 282), (148, 234),
                         (162, 207), (197, 193), (249, 202), (293, 186), (323, 199), (336, 236),
                         (366, 246), (355, 291), (448, 315), (450, 325), (410, 338), (307, 356),
                         (219, 359), (132, 357)]],
                "head": [[(117, 344), (219, 354), (307, 351), (413, 333), (420, 351), (418, 468),
                          (395, 491), (219, 505), (139, 497), (116, 439)]],
            },
            top=[(119, 380), (121, 344), (133, 311), (165, 294), (219, 288), (293, 282),
                 (366, 284), (401, 301), (412, 333), (414, 373)],
            keep=[(177, 380), (185, 362), (205, 353), (227, 351), (249, 353), (268, 362),
                  (276, 390), (265, 440), (227, 455), (185, 440)],
            seam=11,
            antennas=(Antenna((146, 315), (139, 29)), Antenna((357, 300), (399, 23))),
            frames=64,
        ),
        Character(
            "rich",
            cuts={
                "hat": [[(92, 322), (92, 306), (102, 291), (140, 282), (139, 241), (126, 168),
                         (113, 138), (146, 110), (219, 92), (293, 92), (355, 110), (351, 168),
                         (347, 219), (358, 282), (395, 257), (410, 257), (411, 272), (399, 290),
                         (358, 303), (293, 316), (219, 313), (183, 304), (129, 322), (110, 325)]],
                "head": [[(127, 329), (183, 306), (219, 315), (293, 317), (358, 304), (399, 291),
                          (421, 322), (421, 439), (395, 472), (219, 486), (208, 505), (146, 505),
                          (126, 410)]],
            },
            top=[(130, 380), (132, 344), (143, 316), (176, 301), (234, 294), (315, 287),
                 (373, 285), (402, 298), (415, 329), (417, 373)],
            antennas=(Antenna((155, 315), (150, 29)), Antenna((366, 300), (404, 26))),
            frames=72,
        ),
        Character(
            "student",
            cuts={
                "hat": [[(82, 225), (176, 201), (256, 185), (430, 218), (429, 228), (407, 228),
                         (408, 271), (419, 357), (388, 360), (393, 274), (395, 233), (347, 246),
                         (348, 296), (266, 329), (167, 301), (173, 245)]],
                "head": [[(111, 344), (168, 302), (266, 329), (348, 296), (388, 315), (410, 344),
                          (407, 453), (380, 477), (219, 497), (139, 490), (108, 439)]],
            },
            top=[(108, 395), (111, 351), (124, 320), (157, 304), (219, 297), (293, 291),
                 (355, 294), (388, 311), (402, 344), (406, 388)],
            antennas=(Antenna((139, 322), (130, 29)), Antenna((358, 304), (391, 26))),
            scale=0.68,
        ),
    )
}

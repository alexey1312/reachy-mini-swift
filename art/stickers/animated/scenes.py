"""Sixteen scenes: what each character does in one loop, and the reply it gives.

A scene is a pure function of the loop time, 0 to 1. It starts and ends on the rest
pose, so the still that a chat shows first is the one that wears the costume best.
Each one has the same shape: preparation, event, pause, return.
"""

from __future__ import annotations

import math
import random

from rig import INK, Part, Pose, key

TAU = 2 * math.pi
YELLOW, RED = (255, 204, 51, 255), (226, 73, 66, 255)
GREEN, WATER = (52, 199, 89, 255), (74, 168, 240, 255)
FOAM = (214, 238, 255, 255)
STEEL = (168, 172, 178, 255)


def pulse(t: float, centre: float, width: float) -> float:
    """A bump around `centre` that is the same on both sides of the seam."""
    away = (t - centre + 0.5) % 1 - 0.5
    return math.exp(-((away / width) ** 2))


def squash(value: float) -> dict[str, float]:
    """Wider by as much as it is shorter."""
    return {"sx": 2 - value, "sy": value}


def polar(centre, angle: float, radius: float):
    return (centre[0] + radius * math.cos(math.radians(angle)),
            centre[1] + radius * math.sin(math.radians(angle)))


# ---------------------------------------------------------------- effects

def star(centre, radius: float, turn: float = 0.0, fill=YELLOW, points: int = 4,
         inner: float = 0.38, stroke: float = 2.6):
    def draw(stage):
        if radius >= 1.5:
            stage.polygon([polar(centre, turn + i * 180 / points, radius * (1 if i % 2 == 0 else inner))
                           for i in range(2 * points)], fill, stroke)
    return draw


def note(centre, size: float, turn: float, double: bool = False):
    def draw(stage):
        if size < 0.12:
            return
        c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))

        def at(x, y):
            return centre[0] + (x * c - y * s) * size, centre[1] + (x * s + y * c) * size
        if double:
            stage.line([at(-12, 14), at(-12, -18), at(14, -24), at(14, 8)], 5 * size)
            heads = [at(-18, 15), at(8, 9)]
        else:
            stage.line([at(0, 14), at(0, -20), at(13, -11), at(13, -1)], 5 * size)
            heads = [at(-6, 15)]
        for head in heads:
            stage.ellipse(head, 8.5 * size, 6.5 * size, INK)
    return draw


def confetti(centre, u: float, count: int = 14, reach: float = 120.0, seed: int = 4):
    """Paper from one burst. `u` runs from 0 to 1."""
    def draw(stage):
        if not 0 < u < 1:
            return
        dice = random.Random(seed)
        for index in range(count):
            angle = math.radians(200 + 140 * (index + dice.random()) / count)
            speed, spin = reach * (0.65 + 0.5 * dice.random()), 360 * dice.random()
            way = 1 - (1 - u) ** 2
            x = centre[0] + math.cos(angle) * speed * way * 1.15
            y = centre[1] + math.sin(angle) * speed * way + 130 * u * u
            size = 10 * min(1.0, 5 * u, 4 * (1 - u))
            colour = (YELLOW, RED, GREEN, WATER)[index % 4]
            if size > 4:
                stage.polygon([polar((x, y), spin + 500 * u + a, size) for a in (30, 150, 210, 330)],
                              colour)
    return draw


def burst(centre, radius: float, turn: float = 0.0):
    def draw(stage):
        if radius > 4:
            star(centre, radius, turn, YELLOW, 11, 0.66)(stage)
            star(centre, radius * 0.6, turn + 9, (255, 246, 214, 255), 9, 0.62)(stage)
    return draw


def bang(foot, size: float):
    def draw(stage):
        x, y = foot
        if size > 0.1:
            stage.polygon([(x - 8 * size, y - 62 * size), (x + 8 * size, y - 62 * size),
                           (x + 4 * size, y - 20 * size), (x - 4 * size, y - 20 * size)], RED, 2.6)
            stage.ellipse((x, y - 6 * size), 6.5 * size, 6.5 * size, RED, 2.6)
    return draw


def snore(start, u: float):
    def draw(stage):
        size = 13 * min(1.0, 4 * u, 5 * (1 - u)) * (0.6 + 0.6 * u)
        if not 0 < u < 1 or size < 2:
            return
        x, y = start[0] + 34 * u + 8 * math.sin(6 * u), start[1] - 96 * u
        stage.line([(x - size, y - size), (x + size, y - size),
                    (x - size, y + size), (x + size, y + size)], 5.5)
    return draw


def tick(centre, size: float):
    def draw(stage):
        if size > 0.1:
            x, y = centre
            stage.ellipse(centre, 27 * size, 27 * size, GREEN, 3)
            stage.line([(x - 12 * size, y + 1 * size), (x - 3 * size, y + 10 * size),
                        (x + 13 * size, y - 9 * size)], 6.5 * size, (255, 255, 255, 255))
    return draw


def sea(t: float, level: float, height: float):
    def draw(stage):
        def line(shift, lift):
            return [(x, level + lift + height * math.sin(TAU * (x / 120 - shift)))
                    for x in range(96, 417, 8)]
        front = line(2 * t, 0)
        stage.polygon([*front, (404, level + 26), (108, level + 26)], WATER, 3.2)
        stage.line([(x, y + 10) for x, y in front[3:13]], 3.4, FOAM)
        stage.line([(x, y + 12) for x, y in front[22:34]], 3.4, FOAM)
    return draw


# ---------------------------------------------------------------- scenes

def jazzman(t: float) -> Pose:
    """In the groove: rocks to four beats, and on the fourth the hat does a flip."""
    beat = int(t * 4)
    u = t * 4 - beat
    side = -1 if beat % 2 else 1
    sway = key(u, [(0, -side), (0.55, side, "back"), (1, side)])
    dip = pulse(t * 4 % 1, 0.12, 0.13)
    hat = Part(
        dy=key(t, [(0, 0), (0.70, 0), (0.76, 6), (0.86, -104, "out"), (0.97, 3, "in"), (1, 0)]),
        rot=key(t, [(0, 0), (0.76, 0), (0.97, -360), (1, -360)]),
    )
    notes = [
        note((x + 9 * math.sin(TAU * (u + p)), 232 - 120 * u), key(u, [(0, 0), (0.2, 1), (0.7, 1), (1, 0)]),
             12 * math.sin(TAU * u), double)
        for x, p, double in ((82, 0.0, True), (432, 0.5, False))
        for u in [(2 * t + p) % 1]
    ]
    return Pose(rot=9 * sway, dx=-14 * sway, dy=16 * dip, sx=1 + 0.07 * dip, sy=1 - 0.09 * dip,
                left=9 * sway, right=9 * sway, layers={"hat": hat}, effects=tuple(notes))


def rich(t: float) -> Pose:
    """My respects: draws himself up, lifts the top hat, and the monocle glints."""
    hat = Part(
        dx=key(t, [(0, 0), (0.14, 0), (0.32, 22), (0.62, 20), (0.74, 0), (1, 0)]),
        dy=key(t, [(0, 0), (0.14, 6), (0.30, -84, "back"), (0.62, -80), (0.74, 8, "in"),
                   (0.80, -10, "out"), (0.86, 0), (1, 0)]),
        rot=key(t, [(0, 0), (0.14, 0), (0.32, -30, "back"), (0.62, -24), (0.74, 0, "in"), (1, 0)]),
    )
    glint = key(t, [(0, 0), (0.36, 0), (0.44, 1, "out"), (0.50, 0.8), (0.58, 0), (1, 0)])

    def shine(stage):
        star(stage.at((252, 366)), 30 * glint, 200 * t, (255, 255, 255, 255), 4, 0.3, 1.8)(stage)
    return Pose(
        rot=key(t, [(0, 0), (0.12, 4), (0.30, -13, "back"), (0.62, -13), (0.76, 2), (0.86, 0), (1, 0)]),
        dy=key(t, [(0, 0), (0.12, 14), (0.26, -14, "back"), (0.62, -14), (0.74, 12, "in"),
                   (0.84, -4), (0.92, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.12, 0.90), (0.26, 1.07, "back"), (0.62, 1.03), (0.74, 0.88, "in"),
                         (0.84, 1.03), (0.92, 1), (1, 1)])),
        left=key(t, [(0, 0), (0.12, -14), (0.28, 34, "back"), (0.62, 30), (0.76, -10), (0.88, 0), (1, 0)]),
        right=key(t, [(0, 0), (0.12, 14), (0.28, -19, "back"), (0.62, -16), (0.76, 10), (0.88, 0), (1, 0)]),
        layers={"hat": hat}, effects=(shine,))


def student(t: float) -> Pose:
    """Hooray: crouches and jumps, the cap flies up in confetti and lands on the head."""
    spread = key(t, [(0, 0), (0.16, -20), (0.32, 34, "back"), (0.62, 30), (0.78, 0), (1, 0)])
    size = key(t, [(0, 1), (0.2, 1), (0.5, 0.8), (0.78, 1), (1, 1)])
    cap = Part(
        dy=key(t, [(0, 0), (0.16, 0), (0.24, -10), (0.50, -128, "out"), (0.78, 10, "in"),
                   (0.84, -8, "out"), (0.90, 0), (1, 0)]),
        rot=key(t, [(0, 0), (0.20, 0), (0.76, 360, "linear"), (1, 360)]), sx=size, sy=size)
    return Pose(
        rot=key(t, [(0, 0), (0.16, -5), (0.34, 8), (0.50, 0), (1, 0)]),
        dy=key(t, [(0, 0), (0.16, 26), (0.34, -60, "out"), (0.50, 18, "in"), (0.58, -8), (0.66, 0),
                   (0.78, 12, "in"), (0.86, -3), (0.92, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.16, 0.80), (0.26, 1.15, "out"), (0.40, 1.05), (0.50, 0.82, "in"),
                         (0.60, 1.05), (0.68, 1), (0.78, 0.90, "in"), (0.87, 1.03), (0.93, 1), (1, 1)])),
        left=spread, right=-spread, layers={"hat": cap},
        behind=(confetti((256, 270), (t - 0.26) / 0.56, 22, 175),))


def cooking_chief(t: float) -> Pose:
    """Ha-ha: five bursts of laughter, and the toque folds like an accordion."""
    joy = key(t, [(0, 0), (0.12, 1), (0.70, 1), (0.84, 0), (1, 0)])
    hop = abs(math.sin(math.pi * 6 * t))
    fold = 0.34 * (1 - hop) * joy
    toque = Part(dy=-7 * hop * joy, sx=1 + 0.35 * fold, sy=1 - fold, pivot=(270, 304),
                 rot=4 * joy * math.sin(TAU * 3 * t))
    return Pose(rot=joy * (5 + 5 * math.sin(TAU * 1.5 * t)), dy=joy * (6 - 24 * hop),
                **squash(1 - joy * (0.10 - 0.15 * hop)),
                left=joy * (14 + 16 * hop), right=-joy * (14 + 16 * hop), layers={"hat": toque})


def cowboy(t: float) -> Pose:
    """Yee-haw: spins the hat on one antenna and catches it on his head."""
    up = key(t, [(0, 0), (0.10, 0), (0.24, 1, "out"), (0.64, 1), (0.77, 0, "in"), (1, 0)])
    spin = key(t, [(0, 0), (0.10, 0), (0.24, -150, "in"), (0.60, -930, "linear"), (0.77, -1080, "out"),
                   (1, -1080)])
    ring = math.sin(TAU * 4 * t) * key(t, [(0, 0), (0.22, 0), (0.30, 1), (0.58, 1), (0.66, 0), (1, 0)])
    hat = Part(dx=up * (44 + 9 * ring), dy=-138 * up + key(
        t, [(0, 0), (0.77, 0), (0.80, 7, "out"), (0.87, -7), (0.93, 0), (1, 0)]), rot=spin)
    return Pose(
        rot=5 * ring + key(t, [(0, 0), (0.24, 0), (0.36, -5), (0.60, -5), (0.70, 0), (1, 0)]),
        dy=key(t, [(0, 0), (0.09, 16), (0.20, -10, "out"), (0.30, 0), (0.70, 0), (0.80, 18, "out"),
                   (0.90, -4), (0.96, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.09, 0.86), (0.20, 1.08, "out"), (0.30, 1), (0.72, 1),
                         (0.80, 0.84, "out"), (0.90, 1.04), (0.96, 1), (1, 1)])),
        left=key(t, [(0, 0), (0.09, -12), (0.24, 26), (0.62, 26), (0.80, -10), (0.92, 0), (1, 0)]),
        right=8 * ring, layers={"hat": hat})


def farmer(t: float) -> Pose:
    """Taking a break: the hat slides over the lenses, he dozes, then wakes with a start."""
    doze = key(t, [(0, 0), (0.08, 0), (0.28, 1), (0.72, 1), (0.77, 0, "out"), (1, 0)])
    breath = doze * math.sin(TAU * 2.5 * (t - 0.28))
    hat = Part(dy=46 * doze + key(t, [(0, 0), (0.72, 0), (0.82, -62, "out"), (0.92, 5, "in"), (0.96, 0),
                                      (1, 0)]),
               rot=-5 * doze + key(t, [(0, 0), (0.72, 0), (0.82, -14, "out"), (0.92, 0, "in"), (1, 0)]))
    wake = key(t, [(0, 0), (0.72, 0), (0.80, -34, "out"), (0.90, 6, "in"), (0.96, 0), (1, 0)])
    droop = key(t, [(0, 0), (0.10, 0), (0.34, 34), (0.72, 38), (0.78, -22, "out"), (0.94, 0), (1, 0)])
    return Pose(rot=-5 * doze + 1.5 * breath, dy=10 * doze + wake,
                **squash(1 - 0.06 * doze + 0.035 * breath - 0.0025 * wake),
                left=droop, right=-droop, layers={"hat": hat},
                effects=tuple(snore((372, 292), (t - start) / 0.30) for start in (0.26, 0.38, 0.50)))


def explorer(t: float) -> Pose:
    """Found it: looks to one side, looks to the other, stops short."""
    look = key(t, [(0, 0), (0.12, 1), (0.28, 1), (0.42, -1), (0.56, -1), (0.64, 0), (1, 0)])
    found = key(t, [(0, 0), (0.60, 0), (0.70, 1, "back"), (0.88, 1), (0.98, 0), (1, 0)])
    return Pose(
        rot=9 * look, dx=-16 * look,
        dy=key(t, [(0, 0), (0.12, 6), (0.20, 0), (0.28, 0), (0.35, 8), (0.42, 0), (0.56, 0), (0.63, 16),
                   (0.70, -26, "out"), (0.78, 0, "in"), (0.83, 3), (0.88, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.56, 1), (0.63, 0.86), (0.70, 1.10, "out"), (0.79, 0.95), (0.86, 1),
                         (1, 1)])),
        left=17 * look + 16 * found, right=17 * look - 6 * found,
        layers={"hat": Part(dy=key(t, [(0, 0), (0.65, 0), (0.72, -26, "out"), (0.80, 4, "in"), (0.84, 0),
                                       (1, 0)]))},
        effects=(bang((256, 150), 1.15 * found),))


def magician(t: float) -> Pose:
    """Ta-da: the hat comes down over all of him, a flash, and he jumps out."""
    height = 154                    # of his body, from the ground to the brim of the hat
    down = height * 0.99            # the brim, when it stands on the ground
    flat = 0.03                     # he is this tall under it
    inside = 0.345 < t < 0.575
    if t < 0.45:                    # the hat falls, and it presses him flat
        brim = key(t, [(0, 0), (0.08, 5), (0.22, -34, "out"), (0.34, down, "in"), (1, down)])
        tall = max(flat, 1 - max(0.0, brim) / height - 0.05 * pulse(t, 0.08, 0.04))
        jump = 0.0
    else:                           # he jumps, and the hat rides on his head
        head = key(t, [(0, down), (0.575, down), (0.70, -52, "out"), (0.82, 8, "in"), (0.88, 0), (1, 0)])
        tall = key(t, [(0, flat), (0.575, flat), (0.66, 1.12, "out"), (0.80, 0.93), (0.88, 1), (1, 1)])
        jump = head - height * (1 - tall)
        brim = head - key(t, [(0, 0), (0.575, 0), (0.70, 20, "out"), (0.84, 0, "in"), (0.88, 6),
                              (0.92, 0), (1, 0)])
    grow = key(t, [(0, 1), (0.12, 1), (0.24, 1.28), (0.60, 1.28), (0.74, 1), (1, 1)])
    hat = Part(
        dy=brim - 12 * (pulse(t, 0.43, 0.022) + pulse(t, 0.51, 0.022)),
        rot=key(t, [(0, 0), (0.22, 0), (0.34, -3), (0.60, -3), (0.70, 5), (0.84, 0), (1, 0)])
        + 7 * pulse(t, 0.43, 0.025) - 7 * pulse(t, 0.51, 0.025),
        sx=grow, sy=grow, pivot=(265, 285))
    # The antennas fold in behind the cone before the hat stands on the ground.
    fold = key(t, [(0, 0), (0.12, 0), (0.24, 1), (0.575, 1), (0.64, 0), (1, 0)])
    spread = key(t, [(0, 0), (0.575, 0), (0.70, 34, "out"), (0.84, 24), (0.94, 0), (1, 0)])
    flash = key(t, [(0, 0), (0.54, 0), (0.61, 1, "out"), (0.70, 0.92), (0.80, 0), (1, 0)])
    sparks = tuple(
        star(polar((256, 330), angle, 60 + 128 * u), 15 * key(u, [(0, 0), (0.3, 1), (0.6, 1), (1, 0)]),
             260 * t)
        for angle in (-28, -62, -118, -152) for u in [min(1.0, max(0.0, (t - 0.60) / 0.34))])
    return Pose(left=spread - 19 * fold, right=26 * fold - spread,
                layers={"hat": hat, "head": Part(dy=jump, sx=1 - 0.2 * (1 - min(1.0, tall)), sy=tall,
                                                 pivot=(262, 498))},
                hidden=frozenset({"head", "antennas"} if inside else ()),
                behind=(burst((256, 356), 122 * flash, 30 * t),), effects=sparks)


def captain(t: float) -> Pose:
    """Aye: rolls with the sea, levels, and salutes with an antenna."""
    roll = key(t, [(0, 0), (0.06, 1), (0.44, 1), (0.56, 0), (1, 0)])
    salute = key(t, [(0, 0), (0.54, 0), (0.66, 1), (0.84, 1), (0.96, 0), (1, 0)])
    # First the antenna leans out, then it bends back to the cap. The gap opens one time.
    bend = key(t, [(0, 0), (0.59, 0), (0.72, 1), (0.80, 1), (0.90, 0), (1, 0)])
    return Pose(
        rot=roll * 12 * math.sin(TAU * 2 * t) - 3 * salute, dx=-roll * 13 * math.sin(TAU * 2 * t),
        dy=roll * 6 * math.sin(TAU * 4 * t) - 10 + key(
            t, [(0, 0), (0.54, 0), (0.60, 9), (0.67, -7, "back"), (0.84, -5), (0.95, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.54, 1), (0.60, 0.92), (0.68, 1.05, "back"), (0.84, 1.03), (0.95, 1),
                         (1, 1)])),
        left=-roll * 9 * math.sin(TAU * 2 * t), right=-74 * salute - roll * 9 * math.sin(TAU * 2 * t),
        bend_right=150 * bend, effects=(sea(t, 458, 5.5),))


def doctor(t: float) -> Pose:
    """Let me look: the mirror comes down over a lens, glints, and he nods."""
    down = key(t, [(0, 0), (0.10, 0), (0.22, 1, "back"), (0.76, 1), (0.88, 0, "back"), (1, 0)])
    nod = key(t, [(0, 0), (0.48, 0), (0.54, 1), (0.60, 0), (0.66, 1), (0.73, 0), (1, 0)])
    lean = key(t, [(0, 0), (0.22, 0), (0.32, 1), (0.74, 1), (0.84, 0), (1, 0)])
    glint = key(t, [(0, 0), (0.30, 0), (0.37, 1, "out"), (0.42, 0.8), (0.48, 0), (1, 0)])

    def shine(stage):
        star(stage.at((300, 262), "mirror"), 28 * glint, 160 * t, (255, 255, 255, 255), 4, 0.3, 1.8)(stage)
    return Pose(
        rot=-7 * lean - 2 * nod, dx=6 * lean, dy=17 * nod + key(
            t, [(0, 0), (0.08, 5), (0.16, 0), (0.86, 0), (0.92, 4), (1, 0)]),
        sx=1 + 0.05 * lean + 0.03 * nod, sy=1 + 0.05 * lean - 0.07 * nod,
        left=-20 * lean + 9 * nod, right=16 * lean - 9 * nod,
        layers={"mirror": Part(dx=37 * down, dy=56 * down)}, effects=(shine,))


def fisherman(t: float) -> Pose:
    """A bite: the antenna bends like a rod, and a fish jumps out of the water."""
    line = key(t, [(0, 0), (0.05, 0), (0.14, 1), (0.60, 1), (0.66, 0), (1, 0)])
    pull = key(t, [(0, 0), (0.08, 0), (0.18, 0.55), (0.24, 0.30), (0.34, 1), (0.40, 0.75), (0.50, 1.05),
                   (0.57, -0.25, "out"), (0.72, 0), (1, 0)])
    pool = key(t, [(0, 0), (0.04, 0), (0.14, 1), (0.91, 1), (0.98, 0), (1, 0)])
    leap = (t - 0.53) / 0.31
    water = (94, 456)

    def fish(stage):
        if not 0 < leap < 1:
            return
        x, y = 70 + 52 * leap, 496 - 4 * 234 * leap * (1 - leap)
        way = math.degrees(math.atan2(-4 * 234 * (1 - 2 * leap), 52))
        c, s = math.cos(math.radians(way)), math.sin(math.radians(way))

        def at(px, py):
            return x + 1.25 * (px * c - py * s), min(water[1], y + 1.25 * (px * s + py * c))
        wag = 6 * math.sin(TAU * 4 * leap)
        stage.polygon([at(-14, 0), at(-32, -12 + wag), at(-27, wag), at(-32, 12 + wag)], (242, 125, 52, 255),
                      2.6)
        stage.polygon([at(26 * math.cos(a) - 0, 13 * math.sin(a) * (1 - 0.25 * math.cos(a)))
                       for a in (TAU * i / 24 for i in range(24))], (255, 159, 74, 255), 2.8)
        if at(16, -4)[1] == water[1]:       # the head is still, or again, under water
            return
        stage.line([at(4, -10), at(0, 0), at(4, 10)], 2.4)
        stage.ellipse(at(15, -4), 4.2, 4.2, (255, 255, 255, 255))
        stage.ellipse(at(16, -4), 2.4, 2.4, INK)

    def surface(stage):
        if pool > 0.05:
            stage.ellipse(water, 62 * pool, 15 * pool, WATER, 3)
            ripple = (4 * t) % 1
            stage.ring(water, 48 * pool * ripple, 10 * pool * ripple, 2.5, FOAM)
        for start in (0.53, 0.80):
            u = (t - start) / 0.13
            if 0 < u < 1:
                for way, tall in ((-34, 40), (-15, 62), (13, 60), (33, 42)):
                    drop = (water[0] + way * (0.5 + u), water[1] - 6 - 4 * tall * u * (1 - u))
                    stage.ellipse(drop, 6.5 * (1 - 0.6 * u), 8.5 * (1 - 0.6 * u), WATER, 2)

    def tackle(stage):
        if line > 0.02 and stage.tips:
            x, y = stage.tips[0]
            end = (x + (water[0] - x) * line, y + (water[1] - y) * line)
            stage.line([(x, y), end], 2.6)
    return Pose(
        rot=9 * pull, dx=-9 * pull,
        dy=key(t, [(0, 0), (0.50, 6), (0.57, -20, "out"), (0.66, 6, "in"), (0.72, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.50, 0.95), (0.57, 1.09, "out"), (0.66, 0.94, "in"), (0.74, 1), (1, 1)])),
        left=26 * pull, bend_left=62 * pull, right=-16 * pull,
        layers={"hook": Part(rot=-9 * pull + 10 * math.sin(TAU * 2 * t) * pool, pivot=(87, 404)),
                "hat": Part(dy=key(t, [(0, 0), (0.53, 0), (0.61, -30, "out"), (0.70, 4, "in"), (0.75, 0),
                                       (1, 0)]))},
        behind=(fish, surface), effects=(tackle,))


def builder(t: float) -> Pose:
    """On it: throws the screwdriver, catches it, and the hard hat hops."""
    u = min(1.0, max(0.0, (t - 0.12) / 0.48))
    driver = Part(dx=-28 * math.sin(math.pi * u), dy=-4 * 180 * u * (1 - u) + key(
        t, [(0, 0), (0.06, 5), (0.12, 0), (0.60, 0), (0.65, 12, "out"), (0.74, 0), (1, 0)]), rot=-720 * u)
    watch = key(t, [(0, 0), (0.10, 0), (0.24, 1), (0.48, 1), (0.60, 0), (1, 0)])
    return Pose(
        rot=-8 * watch + key(t, [(0, 0), (0.06, 5), (0.14, 0), (0.60, 0), (0.66, -5), (0.76, 0), (1, 0)]),
        dy=key(t, [(0, 0), (0.08, 14), (0.16, -10, "out"), (0.26, 0), (0.60, 0), (0.66, 15, "out"),
                   (0.75, -5), (0.82, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.08, 0.88), (0.16, 1.07, "out"), (0.26, 1), (0.60, 1),
                         (0.66, 0.87, "out"), (0.75, 1.04), (0.82, 1), (1, 1)])),
        left=16 * watch, right=-10 * watch,
        layers={"driver": driver,
                "hat": Part(dy=key(t, [(0, 0), (0.62, 0), (0.72, -58, "out"), (0.82, 5, "in"), (0.86, -5),
                                       (0.90, 0), (1, 0)]),
                            rot=key(t, [(0, 0), (0.62, 0), (0.72, 13, "out"), (0.82, 0, "in"), (1, 0)]))},
        effects=tuple(star(polar((388, 390), angle, 40 + 36 * key(t, [(0, 0), (0.60, 0), (0.74, 1, "out"),
                                                                     (1, 1)])),
                           13 * key(t, [(0, 0), (0.60, 0), (0.65, 1), (0.70, 1), (0.77, 0), (1, 0)]), 20)
                      for angle in (-75, -30, 15)))


def plumber(t: float) -> Pose:
    """Fixed: water sprays, one turn of the wrench, silence."""
    leak = key(t, [(0, 0), (0.04, 0), (0.10, 1, "out"), (0.38, 1), (0.50, 0), (1, 0)])
    turn = key(t, [(0, 0), (0.24, 0), (0.31, 14), (0.48, -62), (0.60, -62), (0.74, 0), (1, 0)])
    nod = key(t, [(0, 0), (0.62, 0), (0.69, 1), (0.76, 0), (0.82, 0.6), (0.89, 0), (1, 0)])
    shake = leak * math.sin(TAU * 11 * t)
    joint = (150, 338)

    def pipe(stage):
        x, y = joint
        stage.polygon([(x - 12, y), (x + 12, y), (x + 12, 474), (x - 12, 474)], STEEL, 3)
        stage.polygon([(x - 19, y - 9), (x + 19, y - 9), (x + 19, y + 13), (x - 19, y + 13)],
                      (196, 150, 74, 255), 3)

    def spray(stage):
        if leak < 0.04:
            return
        x, y = joint
        for index, (reach, tall) in enumerate(((-74, 96), (-44, 132), (-10, 148), (24, 126))):
            path = [(x + reach * leak * u, y - 8 - leak * tall * (1 - (1 - u) ** 2) + 62 * leak * u**4)
                    for u in (i / 10 for i in range(11))]
            stage.line(path, 15 * leak + 4)
            stage.line(path, 10 * leak, WATER)
            for step in range(2):
                u = (5 * t + index * 0.27 + step * 0.5) % 1
                drop = (x + reach * leak * (0.7 + 0.5 * u), y - leak * tall * (1.05 - 0.75 * u * u))
                stage.ellipse(drop, 5.5 * leak, 7 * leak, WATER, 2)
    return Pose(
        rot=4 * leak + 1.6 * shake - 2 * nod, dx=8 * leak + 2 * shake, dy=15 * nod - 3 * leak,
        **squash(1 + 0.03 * leak - 0.07 * nod),
        left=-26 * leak + 7 * nod, right=-16 * leak - 7 * nod,
        layers={"wrench": Part(rot=turn, dx=2 * shake, dy=-15 * nod, pivot=(100, 296)),
                "hat": Part(dy=-9 * leak - 3 * abs(shake) + 5 * nod)},
        behind=(pipe, spray))


def hacker(t: float) -> Pose:
    """Done: symbols run over the lenses, a glitch, a calm nod."""
    run = key(t, [(0, 0), (0.08, 0), (0.14, 1), (0.44, 1), (0.50, 0), (1, 0)])
    nod = key(t, [(0, 0), (0.62, 0), (0.69, 1), (0.77, 0), (1, 0)])
    lean = key(t, [(0, 0), (0.10, 1), (0.48, 1), (0.60, 0), (1, 0)])
    done = key(t, [(0, 0), (0.64, 0), (0.73, 1, "back"), (0.90, 1), (0.98, 0), (1, 0)])
    slices = ()
    if 0.46 < t < 0.60:
        dice = random.Random(int((t - 0.46) * 33))
        slices = tuple((top, top + 26, dice.choice((-26, -15, 0, 14, 25))) for top in range(250, 484, 26))

    def symbols(stage):
        if run < 0.1:
            return
        dice = random.Random(int(t * 33))
        for row in range(4):
            y = 330 + row * 12
            for column in range(11):
                x = 184 + column * 19 + (row % 2) * 6
                if dice.random() < 0.62 * run:
                    width = dice.choice((4, 9, 12))
                    ends = stage.at((x, y)), stage.at((x + width, y))
                    stage.line(ends, 4.6, dice.choice(((110, 255, 140, 255), (190, 255, 205, 255))))
    typing = lean * math.sin(TAU * 9 * t)
    return Pose(
        rot=-3 * lean, dy=8 * lean + 1.6 * typing + 17 * nod, sx=1 + 0.03 * nod, sy=1 - 0.07 * nod,
        left=-9 * lean + 4 * typing + 8 * nod, right=9 * lean + 4 * typing - 8 * nod,
        effects=(symbols, tick((408, 188), done)), slices=slices)


def astronaut(t: float) -> Pose:
    """Lift-off: crouches, rises, and turns over slowly."""
    rise = key(t, [(0, 0), (0.12, 0), (0.34, 1, "out"), (0.72, 1), (0.88, 0, "in"), (1, 0)])
    drift = key(t, [(0, 0), (0.2, 0), (0.4, 1), (0.6, 1), (0.8, 0), (1, 0)]) * math.sin(TAU * 1.5 * t)

    def smoke(stage):
        u = (t - 0.10) / 0.30
        if 0 < u < 1:
            for way, size in ((-1.0, 20), (-0.5, 25), (0.05, 22), (0.55, 26), (1.0, 19)):
                radius = size * math.sin(math.pi * min(1.0, 0.15 + 0.85 * u))
                stage.ellipse((256 + 118 * way * (0.35 + 0.65 * u), 468 - 5 * abs(way)), radius, radius * 0.8,
                              (226, 229, 234, 255), 2.6)
    stars = tuple(star(place, 16 * rise * (0.7 + 0.3 * math.sin(TAU * (3 * t + phase))), 0)
                  for place, phase in (((52, 150), 0.0), ((458, 118), 0.4), ((440, 372), 0.7), ((76, 366), 0.2)))
    return Pose(
        spin=key(t, [(0, 0), (0.18, 0), (0.82, 360), (1, 360)]), dx=9 * drift,
        dy=-112 * rise + key(t, [(0, 0), (0.10, 15), (0.18, 0), (0.88, 0), (0.92, 9, "out"), (0.98, 0),
                                 (1, 0)]),
        **squash(key(t, [(0, 1), (0.10, 0.84), (0.20, 1.08, "out"), (0.34, 1), (0.88, 1), (0.92, 0.90),
                         (0.98, 1), (1, 1)])),
        left=key(t, [(0, 0), (0.10, -12), (0.22, 18), (0.7, 14), (0.92, -10), (1, 0)]),
        right=key(t, [(0, 0), (0.10, 12), (0.22, -18), (0.7, -14), (0.92, 10), (1, 0)]),
        behind=(smoke, *stars))


def update_box(t: float) -> Pose:
    """Surprise: he ducks, the box shakes, a pause, and he springs out."""
    shake = key(t, [(0, 0), (0.24, 0), (0.28, 1), (0.44, 0.8), (0.50, 0), (1, 0)])
    sink = key(t, [(0, 0), (0.06, -6), (0.20, 108, "in"), (0.60, 108), (0.70, -52, "out"), (0.80, 9, "in"),
                   (0.87, -5), (0.93, 0), (1, 0)])
    spread = key(t, [(0, 0), (0.18, -10), (0.58, -10), (0.70, 40, "back"), (0.82, 26), (0.95, 0), (1, 0)])
    tall = key(t, [(0, 1), (0.56, 1), (0.62, 0.9), (0.70, 1.14, "out"), (0.80, 0.92), (0.88, 1), (1, 1)])
    return Pose(
        rot=5.5 * shake * math.sin(TAU * 8 * t), dx=7 * shake * math.sin(TAU * 8 * t + 1),
        dy=-13 * shake * abs(math.sin(TAU * 4 * t)),
        **squash(key(t, [(0, 1), (0.18, 1), (0.22, 0.95), (0.27, 1), (0.52, 1), (0.60, 0.90),
                         (0.68, 1.05, "out"), (0.78, 0.97), (0.86, 1), (1, 1)])),
        left=spread, right=-spread, layers={"head": Part(dy=sink, sx=2 - tall, sy=tall, pivot=(256, 322))},
        behind=(confetti((256, 300), (t - 0.61) / 0.37, 18, 150),))


SCENES = {
    "jazzman": jazzman, "rich": rich, "student": student, "cooking-chief": cooking_chief,
    "cowboy": cowboy, "farmer": farmer, "explorer": explorer, "magician": magician,
    "captain": captain, "doctor": doctor, "fisherman": fisherman, "builder": builder,
    "plumber": plumber, "hacker": hacker, "astronaut": astronaut, "update-box": update_box,
}

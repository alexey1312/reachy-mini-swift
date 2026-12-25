"""What a scene draws beside the robot, and the curves that scenes share."""

from __future__ import annotations

import math
import random

from rig import INK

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


def confetti(centre, u: float, count: int = 14, reach: float = 120.0, seed: int = 4,
             paper: float = 10.0, stroke: float = 0.0):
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
            size = paper * min(1.0, 5 * u, 4 * (1 - u))
            colour = (YELLOW, RED, GREEN, WATER)[index % 4]
            if size > 4:
                stage.polygon([polar((x, y), spin + 500 * u + a, size) for a in (30, 150, 210, 330)],
                              colour, stroke * size / paper)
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

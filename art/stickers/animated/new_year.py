"""Three greetings for the New Year: a hat, a fir tree from two antennas, and sparklers.

They are written like the replies in `reactions.py`: from the neutral face to the
gesture and back. `STARTS` names the moment that the drawer shows.
"""

from __future__ import annotations

import math
import random
from collections.abc import Callable

from effects import FOAM, GREEN, RED, TAU, WATER, YELLOW, polar, pulse, squash, star
from reactions import gaze, starting
from rig import Pose, key

WHITE = (252, 252, 252, 255)
ICE, EMBER, PINE = (120, 178, 232, 255), (255, 150, 50, 255), (40, 140, 70, 255)
LIGHTS = (RED, YELLOW, GREEN, WATER)

# x, the moment it appears, size
FLAKES = ((50, 0.00, 13), (112, 0.55, 10), (398, 0.25, 11), (460, 0.72, 14), (74, 0.80, 9), (438, 0.05, 10))


# ---------------------------------------------------------------- effects

def snow(t: float):
    """Six flakes that fall past him, each one once in a loop."""
    def draw(stage):
        for x, start, full in FLAKES:
            u = (t + start) % 1
            size = full * min(1.0, 8 * u, 8 * (1 - u))
            centre = (x + 10 * math.sin(TAU * (u + start)), 40 + 420 * u)
            if size > 3:
                for arm in range(3):
                    stage.line([polar(centre, 90 * u + 60 * arm + half, size) for half in (0, 180)], 4.2, ICE)
    return draw


def hat(lift: float, sway: float):
    """A red hat on the shell. `sway` moves its loose end."""
    def draw(stage):
        def at(x, y):
            return stage.at((x, y - lift))

        def arc(start, bend, end, steps=14):
            return [tuple((1 - u) ** 2 * a + 2 * u * (1 - u) * b + u * u * c
                          for a, b, c in zip(start, bend, end))
                    for u in (step / steps for step in range(steps + 1))]
        left, right, top, end = (178, 188), (334, 188), (258 + 0.5 * sway, 68), (350 + sway, 134)
        felt = (arc(left, (190, 84), top) + arc(top, (332 + 0.8 * sway, 84), end)
                + arc(end, (300 + 0.5 * sway, 126), right))
        stage.polygon([at(*point) for point in felt], RED, 5)
        stage.ellipse(at(*end), 16, 16, WHITE, 4.5)
        brim = [at(174 + 164 * step / 6, 188) for step in range(7)]
        for point in brim:
            stage.ellipse(point, 17, 17, WHITE, 4.5)
        stage.line(brim, 24, WHITE)
    return draw


def garlands(t: float, lit: float):
    """Three strings of lights between the antennas, lit from the lowest, and then the star."""
    def draw(stage):
        feet, tips = [stage.at((167, 208)), stage.at((345, 208))], stage.tips
        for row, (height, lights) in enumerate(((0.30, 5), (0.58, 3), (0.82, 2))):
            on = min(1.0, max(0.0, 4 * lit - row))
            if on < 0.2:
                continue
            (ax, ay), (bx, by) = ((foot[0] + (tip[0] - foot[0]) * height, foot[1] + (tip[1] - foot[1]) * height)
                                  for foot, tip in zip(feet, tips))
            sag = 4 * (4 + 16 * (1 - height))

            def on_string(u):
                return ax + (bx - ax) * u, ay + (by - ay) * u + sag * u * (1 - u)
            stage.line([on_string(step / 12) for step in range(13)], 3.2, PINE)
            for light in range(lights + 1):
                bright = (light + row + int(8 * t)) % 2
                size = (11 if bright else 8) * on
                stage.ellipse(on_string(light / lights), size, size, LIGHTS[(light + 3 * row) % 4], 2.6)
        size = 34 * max(0.0, 4 * lit - 3) * (1 + 0.12 * math.sin(TAU * 4 * t))
        top = (sum(x for x, _ in tips) / 2, min(y for _, y in tips) - 10)
        star(top, size, -90 + 10 * math.sin(TAU * 2 * t), YELLOW, 5, 0.48, 3.4)(stage)
    return draw


def sparks(t: float, strength: float):
    """A sparkler on the tip of each antenna."""
    def draw(stage):
        if strength < 0.15:
            return
        for side, tip in enumerate(stage.tips):
            dice = random.Random(100 * side + int(33 * t))
            turn = 360 * dice.random()
            for ray in range(11):
                angle = turn + ray * 360 / 11
                stage.line([polar(tip, angle, 12 * strength),
                            polar(tip, angle, (26 + 14 * dice.random()) * strength)],
                           4, YELLOW if ray % 2 else EMBER)
            star(tip, 20 * strength, turn, (255, 246, 214, 255), 6, 0.5, 2.6)(stage)
    return draw


def firework(centre, u: float, colour, reach: float = 46.0):
    """One burst. `u` runs from 0 to 1."""
    def draw(stage):
        if 0.04 < u < 0.88:                 # gone while its colour still shows
            radius = reach * (1 - (1 - u) ** 2)
            for ray in range(10):
                width = 10 * min(1.0, 3 * (1 - u) + 0.3)
                end = polar(centre, 36 * ray, radius)
                stage.line([polar(centre, 36 * ray, radius * (0.25 + 0.5 * u)), end], 0.6 * width, colour)
                stage.ellipse(end, 0.6 * width, 0.6 * width, colour)
    return draw


# ---------------------------------------------------------------- scenes

def santa_hat(t: float) -> Pose:
    """A New Year hat: he sways in the snow, and a hop throws the hat up and catches it."""
    sway = math.sin(TAU * 2 * t) * key(t, [(0, 1), (0.48, 1), (0.58, 0), (0.86, 0), (0.96, 1), (1, 1)])
    hop = key(t, [(0, 0), (0.56, 0), (0.64, 14), (0.72, -26, "out"), (0.80, 10, "in"), (0.90, 0), (1, 0)])
    lift = key(t, [(0, 0), (0.66, 0), (0.75, 34, "out"), (0.84, 0, "in"), (1, 0)])
    loose = 15 * math.sin(TAU * 2 * (t - 0.07)) + 16 * pulse(t, 0.87, 0.04) - 14 * pulse(t, 0.76, 0.05)
    return Pose(
        rot=6 * sway, dy=10 + hop, left=28 + 8 * sway, right=-28 + 8 * sway,
        **squash(key(t, [(0, 1), (0.56, 1), (0.64, 0.88), (0.71, 1.06, "out"), (0.76, 1),
                         (0.84, 0.92, "in"), (0.92, 1), (1, 1)])),
        layers=gaze(6 * sway, -12 * pulse(t, 0.75, 0.07)),
        behind=(snow(t),), effects=(hat(lift, loose),))


def fir_tree(t: float) -> Pose:
    """A fir tree: the antennas meet, the lights go on, and the star comes last."""
    close = key(t, [(0, 0), (0.05, 0), (0.12, -0.15), (0.26, 1, "back"), (0.86, 1), (0.97, 0), (1, 0)])
    lit = key(t, [(0, 0), (0.26, 0), (0.50, 1, "linear"), (0.80, 1), (0.87, 0, "linear"), (1, 0)])
    proud = pulse(t, 0.54, 0.05)
    return Pose(dy=key(t, [(0, 0), (0.12, 14), (0.26, 18), (0.86, 18), (1, 0)]),
                rot=3 * math.sin(TAU * 2 * t) * key(t, [(0, 0), (0.5, 0), (0.6, 1), (0.8, 1), (0.9, 0), (1, 0)]),
                left=-41 * close, right=41 * close, **squash(1 - 0.06 * proud),
                layers=gaze(0, -18 * lit), behind=(snow(t),), effects=(garlands(t, lit),))


def sparklers(t: float) -> Pose:
    """Sparklers: both antennas burn at the tip, and he waves them under three fireworks."""
    burn = key(t, [(0, 0), (0.10, 0), (0.20, 1, "back"), (0.82, 1), (0.92, 0), (1, 0)])
    wave = math.sin(TAU * 3 * t) * key(t, [(0, 0), (0.14, 0), (0.28, 1), (0.76, 1), (0.90, 0), (1, 0)])
    return Pose(dy=24 * burn - 10 * abs(wave), rot=4 * wave,
                left=13 * burn + 8 * wave, right=-13 * burn + 8 * wave,
                layers=gaze(8 * wave, -14 * burn),
                behind=tuple(firework(centre, (t - start) / 0.22, colour) for centre, start, colour in
                             (((176, 74), 0.22, WATER), ((336, 74), 0.40, GREEN), ((256, 88), 0.58, RED))),
                effects=(sparks(t, burn),))


STARTS: dict[str, tuple[Callable[[float], Pose], float]] = {
    "santa-hat": (santa_hat, 0.12), "fir-tree": (fir_tree, 0.62), "sparklers": (sparklers, 0.70),
}

GREETINGS = {name: starting(*written) for name, written in STARTS.items()}

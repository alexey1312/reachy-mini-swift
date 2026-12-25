"""Eight replies without a costume. The head and the antennas say each one.

A scene here is written from the neutral face to the gesture and back, like the others.
`REACTIONS` then starts each loop at its gesture: the drawer and a chat show the first
frame, and with the neutral face there all eight would look the same.
"""

from __future__ import annotations

import math
from collections.abc import Callable

from effects import INK, RED, TAU, WATER, YELLOW, confetti, polar, pulse, snore, squash, tick
from rig import Part, Pose, key

SHINE = (255, 196, 192, 255)


def gaze(x: float = 0.0, y: float = 0.0) -> dict[str, Part]:
    """Where he looks: the lenses move on the shell."""
    return {"lenses": Part(dx=x, dy=y)}


# ---------------------------------------------------------------- effects

def heart(centre, size: float, turn: float = 0.0):
    def draw(stage):
        if size < 2:
            return
        c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn))
        points = []
        for index in range(48):
            u = TAU * index / 48
            x = size * math.sin(u) ** 3
            y = -size / 16 * (13 * math.cos(u) - 5 * math.cos(2 * u) - 2 * math.cos(3 * u) - math.cos(4 * u))
            points.append((centre[0] + x * c - y * s, centre[1] + x * s + y * c))
        stage.polygon(points, RED, 3.2)
        if size > 18:
            stage.ellipse((centre[0] - 0.42 * size, centre[1] - 0.34 * size),
                          0.15 * size, 0.12 * size, SHINE)
    return draw


def moon(centre, size: float):
    """A crescent: an outer arc, open toward a second centre, and an arc about that centre."""
    def draw(stage):
        if size < 3:
            return
        outer = [polar(centre, angle, size) for angle in range(20, 261, 10)]
        cut = (centre[0] + 0.42 * size, centre[1] - 0.36 * size)
        (first, near), (last, far) = (
            (math.degrees(math.atan2(y - cut[1], x - cut[0])), math.dist((x, y), cut))
            for x, y in (outer[-1], outer[0]))
        sweep = (last - first) % -360
        inner = [polar(cut, first + sweep * i / 20, near + (far - near) * i / 20) for i in range(21)]
        stage.polygon(outer + inner, YELLOW, 3.2)
    return draw


def drop(centre, size: float):
    def draw(stage):
        if size >= 2:
            tip = (centre[0], centre[1] - 1.7 * size)
            stage.polygon([tip, *(polar(centre, angle, size) for angle in range(-35, 216, 12))], WATER, 3)
    return draw


def waving(strength: float):
    """Two arcs beside the tip of the right antenna."""
    def draw(stage):
        if strength >= 0.15:
            for radius in (26, 40):
                stage.line([polar(stage.tips[1], angle, radius) for angle in range(-50, 31, 8)],
                           5 * strength, INK)
    return draw


# ---------------------------------------------------------------- scenes

def hello(t: float) -> Pose:
    """Hello: a small jump, he tilts his head and waves an antenna."""
    on = key(t, [(0, 0), (0.10, 1), (0.76, 1), (0.92, 0), (1, 0)])
    wave = on * math.sin(TAU * 4 * (t - 0.10))
    return Pose(
        rot=9 * on + 2 * wave, dx=-10 * on,
        dy=key(t, [(0, 0), (0.08, 12), (0.18, -16, "out"), (0.28, 0, "in"), (1, 0)]),
        **squash(key(t, [(0, 1), (0.08, 0.90), (0.18, 1.07, "out"), (0.28, 0.97), (0.36, 1), (1, 1)])),
        left=8 * on, right=-22 * on - 30 * wave, layers=gaze(10 * on, -8 * on), effects=(waving(on),))


def yes(t: float) -> Pose:
    """Yes: two nods, and a tick."""
    down = sum(key(t, [(0, 0), (start, 0), (start + 0.10, 1, "out"), (start + 0.22, 0), (1, 0)])
               for start in (0.06, 0.30))
    done = key(t, [(0, 0), (0.50, 0), (0.60, 1, "back"), (0.86, 1), (0.96, 0), (1, 0)])
    spread = 26 * down - 4 * done
    return Pose(dy=26 * down - 8 * done, **squash(1 - 0.10 * down + 0.03 * done),
                left=spread, right=-spread, layers=gaze(0, 24 * down - 8 * done),
                effects=(tick((424, 150), 1.6 * done),))


def no(t: float) -> Pose:
    """No: the antennas make a cross, and he shakes his head."""
    side = key(t, [(0, 0), (0.10, 0), (0.18, -1), (0.32, 1), (0.46, -1), (0.60, 1), (0.70, 0), (1, 0)])
    cross = key(t, [(0, 0), (0.04, 0), (0.18, 1, "back"), (0.80, 1), (0.94, 0), (1, 0)])
    return Pose(rot=-4 * side, dx=16 * side, dy=6 * cross, left=-64 * cross, right=64 * cross,
                layers={"lenses": Part(dx=19 * side, dy=4 * cross, sx=1 - 0.10 * abs(side))})


def thanks(t: float) -> Pose:
    """Thank you: a bow, and a heart goes up."""
    bow = key(t, [(0, 0), (0.08, -0.12), (0.26, 1), (0.46, 1), (0.62, 0, "back"), (1, 0)])
    size = key(t, [(0, 0), (0.20, 0), (0.34, 1, "back"), (0.86, 1), (0.96, 0), (1, 0)])
    rise = key(t, [(0, 0), (0.20, 0), (0.86, 1, "out"), (1, 1)])
    return Pose(rot=-5 * bow, dx=-9 * bow, dy=30 * bow, **squash(1 - 0.14 * bow),
                left=40 * bow, right=-40 * bow, bend_left=90 * bow, bend_right=-90 * bow,
                layers=gaze(0, 32 * bow),
                effects=(heart((256, 178 - 58 * rise), 34 * size, 9 * math.sin(TAU * 2 * t)),))


def hooray(t: float) -> Pose:
    """Hooray: two jumps in confetti."""
    spread = key(t, [(0, 0), (0.12, -20), (0.26, 33, "back"), (0.56, 28), (0.70, 36), (0.88, 0), (1, 0)])
    shake = 12 * math.sin(TAU * 6 * t) * pulse(t, 0.40, 0.18)
    return Pose(
        rot=key(t, [(0, 0), (0.12, -4), (0.30, 8), (0.48, 0), (0.66, -7), (0.80, 0), (1, 0)]),
        dy=key(t, [(0, 0), (0.12, 22), (0.30, -60, "out"), (0.46, 16, "in"), (0.52, 16),
                   (0.66, -42, "out"), (0.80, 10, "in"), (0.90, 0), (1, 0)]),
        **squash(key(t, [(0, 1), (0.12, 0.80), (0.22, 1.12, "out"), (0.36, 1.03), (0.47, 0.80, "in"),
                         (0.58, 1.10, "out"), (0.70, 1), (0.80, 0.88, "in"), (0.90, 1), (1, 1)])),
        left=spread + shake, right=-spread + shake, layers=gaze(0, -12 * pulse(t, 0.40, 0.2)),
        behind=(confetti((256, 250), (t - 0.10) / 0.72, 20, 180, paper=15, stroke=2.4),))


def hug(t: float) -> Pose:
    """A hug: the antennas close around a heart and press it twice."""
    close = key(t, [(0, 0), (0.06, 0), (0.26, 1), (0.80, 1), (0.94, 0), (1, 0)])
    press = pulse(t, 0.44, 0.06) + pulse(t, 0.62, 0.06)
    size = key(t, [(0, 0), (0.20, 0), (0.32, 1, "back"), (0.80, 1), (0.92, 0), (1, 0)])
    curl = (175 + 22 * press) * close

    def held(stage):
        heart(stage.at((256, 118)), (50 + 10 * press) * size)(stage)
    return Pose(rot=5 * close * math.sin(TAU * 2 * (t - 0.06)), dy=10 * close, **squash(1 - 0.05 * press),
                left=52 * close, right=-52 * close, bend_left=-curl, bend_right=curl,
                layers=gaze(0, -16 * close), behind=(held,))


def sorry(t: float) -> Pose:
    """Sorry: he droops and looks down with a tear, and then looks up for the answer."""
    low = key(t, [(0, 0), (0.20, 1), (0.52, 1), (0.62, 0.75), (0.76, 0.75), (0.94, 0), (1, 0)])
    peek = key(t, [(0, 0), (0.54, 0), (0.62, 1), (0.76, 1), (0.84, 0), (1, 0)])
    fall = min(1.0, max(0.0, (t - 0.22) / 0.36))
    tear = 19 * key(fall, [(0, 0), (0.2, 1), (0.8, 1), (1, 0)])
    return Pose(rot=-9 * low, dx=-17 * low, dy=18 * low, **squash(1 - 0.10 * low),
                left=42 * low, right=-42 * low, bend_left=104 * low, bend_right=-104 * low,
                layers=gaze(-10 * low + 12 * peek, 30 * low - 26 * peek),
                effects=(drop((372, 196 + 74 * fall), tear),))


def good_night(t: float) -> Pose:
    """Good night: the antennas go down one after the other, and he sleeps under the moon."""
    low = key(t, [(0, 0), (0.06, -0.08), (0.32, 1), (0.80, 1), (0.92, 0), (1, 0)])
    left = key(t, [(0, 0), (0.08, 0), (0.24, 1), (0.80, 1), (0.92, 0), (1, 0)])
    right = key(t, [(0, 0), (0.20, 0), (0.36, 1), (0.80, 1), (0.92, 0), (1, 0)])
    # The moon is where the left antenna stands: it comes after it, and it goes before it.
    light = key(t, [(0, 0), (0.24, 0), (0.36, 1, "back"), (0.74, 1), (0.82, 0), (1, 0)])
    breath = low * math.sin(TAU * 2 * (t - 0.30))
    return Pose(rot=-7 * low, dx=-12 * low, dy=14 * low, **squash(1 - 0.07 * low + 0.03 * breath),
                left=40 * left, right=-40 * right, bend_left=108 * left, bend_right=-108 * right,
                layers=gaze(0, 24 * low),
                effects=(moon((150, 128), 50 * light),
                         *(snore((300, 196), (t - start) / 0.32) for start in (0.30, 0.44, 0.58))))


# Each scene as it is written, and the moment of its gesture.
STARTS: dict[str, tuple[Callable[[float], Pose], float]] = {
    "hello": (hello, 0.22), "yes": (yes, 0.66), "no": (no, 0.36), "thanks": (thanks, 0.40),
    "hooray": (hooray, 0.43), "hug": (hug, 0.50), "sorry": (sorry, 0.40), "good-night": (good_night, 0.54),
}


def starting(scene: Callable[[float], Pose], start: float) -> Callable[[float], Pose]:
    return lambda t: scene((t + start) % 1)


REACTIONS = {name: starting(*written) for name, written in STARTS.items()}

"""Cut-out rig for the Reachy stickers.

A still is one flat picture with a white outline baked in. This module takes the ink
out of it, cuts the ink into layers, moves the layers, draws the antennas as bendy
rods, and then draws the outline again around whatever the frame holds. That is why
nothing here can leave a cut antenna tip or a ragged edge: no baked outline survives.

Coordinates are pixels of the 512 px still and of the 512 px frame. Angles are in
degrees, positive counter-clockwise. Everything is composed at twice that size.
"""

from __future__ import annotations

import math
from collections.abc import Callable, Iterable
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter
from scipy import ndimage

ART = Path(__file__).resolve().parent.parent
SIZE = 512
FPS = 30
K = 2                                   # composition scale
WORK = SIZE * K

INK = (18, 18, 20, 255)
SHELL = (236, 235, 227, 255)
SHADE = (196, 196, 198, 255)
WHITE, RIM = (244, 245, 246), (203, 204, 207)
WHITE_RADIUS, RIM_RADIUS = 11.8, 13.2
# A gap that the outline closes by accident shows the bubble through it, unless it is
# this small (work pixels squared): then it reads as a hole in the sticker.
LARGEST_FILLED_HOLE = 900
HAT_SHADOW = 44                         # how far down the shell a brim throws it, work px
SMALLEST_INK = 220                      # a scrap of the baked grey rim, still px squared

ANTENNA_HZ, ANTENNA_DAMPING = 3.4, 0.33
LARGEST_SWING, LARGEST_BEND = 75.0, 55.0

Point = tuple[float, float]


@dataclass(frozen=True)
class Antenna:
    root: Point
    tip: Point


@dataclass(frozen=True)
class Part:
    """How far a layer is from its place on the body. The offset is in frame pixels."""

    dx: float = 0.0
    dy: float = 0.0
    rot: float = 0.0
    sx: float = 1.0
    sy: float = 1.0
    pivot: Point | None = None          # a still point; the middle of the layer when absent


@dataclass(frozen=True)
class Pose:
    rot: float = 0.0                    # about the neck
    spin: float = 0.0                   # about the middle of the head
    dx: float = 0.0
    dy: float = 0.0
    sx: float = 1.0
    sy: float = 1.0
    left: float = 0.0                   # antennas, from their rest angle
    right: float = 0.0
    bend_left: float = 0.0              # on top of the bend that the motion makes
    bend_right: float = 0.0
    layers: dict[str, Part] = field(default_factory=dict)
    hidden: frozenset[str] = frozenset()
    behind: tuple[Callable[[Stage], None], ...] = ()
    effects: tuple[Callable[[Stage], None], ...] = ()
    slices: tuple[tuple[float, float, float], ...] = ()     # top, bottom, shift


@dataclass
class Stage:
    """What an effect draws on, and where the body is in this frame."""

    draw: ImageDraw.ImageDraw
    matrices: dict[str, np.ndarray]
    scale: float
    tips: list[Point] = field(default_factory=list)     # of the antennas, left then right

    def at(self, point: Point, layer: str = "body") -> Point:
        return apply(self.matrices[layer], point)

    def line(self, points: Iterable[Point], width: float, fill=INK) -> None:
        self.draw.line([(x * K, y * K) for x, y in points], fill=fill,
                       width=max(1, round(width * K)), joint="curve")

    def polygon(self, points: Iterable[Point], fill, stroke: float = 0.0) -> None:
        path = [(x * K, y * K) for x, y in points]
        self.draw.polygon(path, fill=fill)
        if stroke:
            self.draw.line([*path, path[0], path[1]], fill=INK,
                           width=round(stroke * K), joint="curve")

    def ellipse(self, centre: Point, rx: float, ry: float, fill, stroke: float = 0.0) -> None:
        x, y = centre
        self.draw.ellipse([(x - rx) * K, (y - ry) * K, (x + rx) * K, (y + ry) * K], fill=fill,
                          outline=INK if stroke else None, width=round(stroke * K))

    def ring(self, centre: Point, rx: float, ry: float, width: float, colour) -> None:
        x, y = centre
        self.draw.ellipse([(x - rx) * K, (y - ry) * K, (x + rx) * K, (y + ry) * K], outline=colour,
                          width=round(width * K))


# ---------------------------------------------------------------- timing

EASES = {
    "linear": lambda u: u,
    "io": lambda u: u * u * (3 - 2 * u),
    "in": lambda u: u**3,
    "out": lambda u: 1 - (1 - u) ** 3,
    "back": lambda u: 1 + 2.7 * (u - 1) ** 3 + 1.7 * (u - 1) ** 2,
}


def key(t: float, keys: list[tuple]) -> float:
    """The value at `t` of `(time, value[, ease])` keys; the ease leads to its own key."""
    if t <= keys[0][0]:
        return keys[0][1]
    for (start, before, *_), (end, after, *ease) in zip(keys, keys[1:]):
        if t <= end:
            return before + (after - before) * EASES[ease[0] if ease else "io"](
                (t - start) / (end - start)
            )
    return keys[-1][1]


# ---------------------------------------------------------------- geometry

def translate(x: float, y: float) -> np.ndarray:
    return np.array([[1, 0, x], [0, 1, y], [0, 0, 1]], float)


def scaling(x: float, y: float) -> np.ndarray:
    return np.diag([x, y, 1.0])


def rotation(angle: float) -> np.ndarray:
    c, s = math.cos(math.radians(angle)), math.sin(math.radians(angle))
    return np.array([[c, s, 0], [-s, c, 0], [0, 0, 1]], float)


def about(point: Point, matrix: np.ndarray) -> np.ndarray:
    return translate(*point) @ matrix @ translate(-point[0], -point[1])


def apply(matrix: np.ndarray, point: Point) -> Point:
    x, y, _ = matrix @ np.array([point[0], point[1], 1.0])
    return float(x), float(y)


def warp(image: Image.Image, matrix: np.ndarray) -> Image.Image:
    inverse = np.linalg.inv(scaling(K, K) @ matrix @ scaling(1 / K, 1 / K))
    return image.transform((WORK, WORK), Image.AFFINE, tuple(inverse[:2].ravel()), Image.BICUBIC)


def curve(points: list[Point], steps: int = 12) -> list[Point]:
    """An open Catmull-Rom spline through the points."""
    ends = [points[0], *points, points[-1]]
    path = []
    for index in range(1, len(ends) - 2):
        a, b, c, d = (np.array(p, float) for p in ends[index - 1:index + 3])
        for step in range(steps):
            u = step / steps
            path.append(tuple(0.5 * (2 * b + (c - a) * u + (2 * a - 5 * b + 4 * c - d) * u * u
                                     + (3 * b - a - 3 * c + d) * u**3)))
    return [*path, points[-1]]


# ---------------------------------------------------------------- the still

def ink(still: Image.Image) -> Image.Image:
    """The still without its outline.

    The outline is every pale, colourless pixel that a flood from outside reaches: the
    black contour stops the flood, so a white toque keeps its white.
    """
    pixels = np.array(still)
    alpha = pixels[..., 3]
    high = pixels[..., :3].max(axis=2).astype(int)
    low = pixels[..., :3].min(axis=2).astype(int)
    pale = (alpha < 60) | ((low > 150) & (high - low < 22))
    labels, _ = ndimage.label(pale)
    outside = np.unique(np.r_[labels[0], labels[-1], labels[:, 0], labels[:, -1]])
    keep = ~np.isin(labels, outside[outside > 0]) & (alpha > 60)
    labels, count = ndimage.label(keep)
    areas = ndimage.sum(keep, labels, range(1, count + 1))
    large = [i + 1 for i in range(count) if areas[i] > SMALLEST_INK]
    pixels[~np.isin(labels, large)] = 0
    return Image.fromarray(pixels)


def _mask(polygons) -> Image.Image:
    mask = Image.new("L", (WORK, WORK))
    for polygon in polygons:
        ImageDraw.Draw(mask).polygon([(x * K, y * K) for x, y in polygon], fill=255)
    return mask


def _painted_top(points: list[Point]) -> Image.Image:
    """The part of the shell that a hat hides in the still, painted as Pollen paints it."""
    path = [(x * K, y * K) for x, y in curve(points)]
    base = Image.new("RGBA", (WORK, WORK))
    ImageDraw.Draw(base).polygon(path, fill=SHADE)
    lit = Image.new("L", (WORK, WORK))
    ImageDraw.Draw(lit).polygon([(x + 27 * K, y + 11 * K) for x, y in path], fill=255)
    base.paste(SHELL, (0, 0), ImageChops.multiply(lit, base.getchannel("A")))
    ImageDraw.Draw(base).line(path, fill=INK, width=round(3.6 * K), joint="curve")
    return base


def _without_scraps(layer: Image.Image, mask: Image.Image, head: Image.Image) -> Image.Image:
    """A layer without the slivers of pale shell that its cut took along.

    A sliver is pale, small, open to the cut, and on the head. The white of a toque is
    pale too, but its black contour keeps it from the cut.
    """
    pixels = np.array(layer)
    solid = pixels[..., 3] > 40
    colour = pixels[..., :3].astype(int)
    pale = solid & (colour.min(axis=2) > 120) & (np.ptp(colour, axis=2) < 26)
    inside = np.asarray(mask) > 0
    near = np.asarray(head.filter(ImageFilter.MaxFilter(9))) > 0
    edge = near & inside & ~ndimage.binary_erosion(inside, np.ones((3, 3)), iterations=3)
    labels, count = ndimage.label(pale)
    if count:
        every = range(1, count + 1)
        areas, touching = ndimage.sum(pale, labels, every), ndimage.sum(edge, labels, every)
        scraps = [i + 1 for i in range(count) if touching[i] and areas[i] < 0.1 * solid.sum()]
        grown = ndimage.binary_dilation(np.isin(labels, scraps), iterations=2)
        pixels[..., 3][grown & ~(solid & (colour.max(axis=2) < 90))] = 0
    return Image.fromarray(pixels)


def _shell(whole: Image.Image, shadow: Image.Image) -> Image.Image:
    """The pale ink, and with it the thin dark scraps that a hat leaves on the shell."""
    light = np.asarray(whole.convert("RGB")).mean(axis=2)
    dark = (light < 130) & (np.asarray(whole.getchannel("A")) > 128)
    labels, count = ndimage.label(dark)
    areas = ndimage.sum(dark, labels, range(1, count + 1))
    scraps = np.isin(labels, [i + 1 for i in range(count) if areas[i] < 1500])
    scraps &= np.asarray(shadow) > 0
    pale = np.clip((light - 90) * 4.25, 0, 255)
    return Image.fromarray(np.where(ndimage.binary_dilation(scraps), 255, pale).astype(np.uint8))


def cut(character) -> dict[str, Image.Image]:
    """The layers of a character at the composition scale, each in its place."""
    if character.drawing:
        return character.drawing()
    still = Image.open(ART / f"{character.name}.png").convert("RGBA")
    whole = ink(still).resize((WORK, WORK), Image.LANCZOS)
    taken = Image.new("L", (WORK, WORK))
    layers = {}
    for name, polygons in character.cuts.items():
        mask = _mask(polygons)
        above = taken
        if name in character.patches or (name == "head" and character.top):
            above = taken.filter(ImageFilter.MaxFilter(character.seam * 2 + 1))
        if name == "head" and character.top:
            above = above.filter(ImageFilter.MaxFilter(9)).filter(ImageFilter.GaussianBlur(5))
        mask = ImageChops.subtract(mask, above)
        if name == "head" and character.top:
            # The hat throws a shadow on the shell. Fade the shell there into the painted
            # one; the lenses and the contour are dark, and they stay.
            shadow = Image.fromarray(ndimage.maximum_filter(        # Pillow needs seconds for this
                np.asarray(_mask(character.cuts["hat"])), 2 * HAT_SHADOW + 1))
            painted = _painted_top(character.top).getchannel("A").filter(ImageFilter.MinFilter(25))
            shadow = ImageChops.multiply(shadow, painted).filter(ImageFilter.GaussianBlur(4))
            mask = ImageChops.subtract(mask, ImageChops.multiply(shadow, _shell(whole, shadow)))
        layer = whole.copy()
        soft = mask.filter(ImageFilter.GaussianBlur(1))
        layer.putalpha(ImageChops.multiply(whole.getchannel("A"), soft))
        if name == "hat":
            head = ImageChops.lighter(_mask(character.cuts["head"]), _mask([character.top]))
            layer = _without_scraps(layer, mask, head)
        base = Image.new("RGBA", (WORK, WORK))
        if name == "head" and character.top:
            base = _painted_top(character.top)
        for polygon, colour in character.patches.get(name, ()):
            path = [(x * K, y * K) for x, y in polygon]
            draw = ImageDraw.Draw(base)
            draw.polygon(path, fill=colour)
            draw.line([*path, path[0], path[1]], fill=INK, width=round(3.6 * K), joint="curve")
        base.alpha_composite(layer)
        layers[name] = base
        taken = ImageChops.lighter(taken, _mask(polygons))
    return layers


# ---------------------------------------------------------------- the frame

def outline(layer: Image.Image) -> Image.Image:
    """The frame at its final size: a grey rim, a white band, and the ink on top."""
    solid = np.asarray(layer.getchannel("A")) > 110
    distance = ndimage.distance_transform_edt(~solid) / K
    covers = {radius: np.clip(radius + 0.25 - distance, 0.0, 1.0)
              for radius in (RIM_RADIUS, WHITE_RADIUS)}
    # One decision for each hole, and both bands follow it. A hole is smaller in the rim
    # than in the white band, so two decisions could fill it with grey alone.
    white = covers[WHITE_RADIUS]
    holes = ndimage.binary_fill_holes(white > 0.5) & (white < 1)
    labels, count = ndimage.label(holes)
    filled = np.zeros_like(holes)
    if count:
        every = range(1, count + 1)
        clear = ndimage.sum(covers[RIM_RADIUS] == 0, labels, every)
        depths = ndimage.maximum(distance, labels, every)
        filled = np.isin(labels, [i + 1 for i in range(count)
                                  if clear[i] < LARGEST_FILLED_HOLE or depths[i] < RIM_RADIUS + 3])
    frame = Image.new("RGBA", (SIZE, SIZE))
    for radius, colour in ((RIM_RADIUS, RIM), (WHITE_RADIUS, WHITE)):
        cover = np.where(filled, 1.0, covers[radius]).reshape(SIZE, K, SIZE, K).mean(axis=(1, 3))
        band = np.zeros((SIZE, SIZE, 4), np.uint8)
        band[..., :3] = colour
        band[..., 3] = np.rint(cover * 255)
        frame.alpha_composite(Image.fromarray(band))
    frame.alpha_composite(layer.resize((SIZE, SIZE), Image.LANCZOS))
    return frame


def _rod(draw, root: Point, angle: float, bend: float, length: float, thick: float) -> Point:
    """One antenna on a canvas twice the composition scale, so the thin rod is smooth."""
    unit = 2 * K
    points, (x, y), steps = [], root, 40
    for step in range(steps + 1):
        points.append((x * unit, y * unit))
        lean = math.radians(angle + bend * (step / steps) ** 1.3)
        x -= math.sin(lean) * length / steps
        y -= math.cos(lean) * length / steps
    width = 3.8 * thick * unit
    draw.line(points, fill=INK, width=round(width), joint="curve")
    coil = []
    for step in range(6, 15):
        (ax, ay), (bx, by) = points[step], points[step + 1]
        run = math.hypot(bx - ax, by - ay)
        side = (1 if step % 2 else -1) * 8 * thick * unit
        coil.append((ax - (by - ay) / run * side, ay + (bx - ax) / run * side))
    draw.line(coil, fill=INK, width=round(width * 0.95), joint="curve")
    cap, radius = (38, 38, 42, 255), 4.4 * thick * unit
    draw.line(points[-6:], fill=cap, width=round(2 * radius), joint="curve")
    for px, py in (points[-6], points[-1]):
        draw.ellipse([px - radius, py - radius, px + radius, py + radius], fill=cap)
    return points[-1][0] / unit, points[-1][1] / unit


def _follow(poses: list[Pose], side: int) -> tuple[list[float], list[float]]:
    """Antennas chase their target as a spring, and the head drags them along."""
    count, angle, speed = len(poses), 0.0, 0.0
    angles, bends = [0.0] * count, [0.0] * count
    stiff, substeps = math.tau * ANTENNA_HZ, 4
    dt = 1 / FPS / substeps
    for _ in range(5):                  # laps, until the loop is closed
        for i, pose in enumerate(poses):
            after, before = poses[(i + 1) % count], poses[i - 1]
            pull_x = (after.dx - 2 * pose.dx + before.dx) * FPS * FPS * 0.10
            pull_y = (after.dy - 2 * pose.dy + before.dy) * FPS * FPS * 0.05 * side
            target = pose.left if side > 0 else pose.right
            for _ in range(substeps):
                force = stiff * stiff * (target - angle) - 2 * ANTENNA_DAMPING * stiff * speed
                speed += (force + pull_x - pull_y) * dt
                angle += speed * dt
            angles[i] = max(-LARGEST_SWING, min(LARGEST_SWING, angle))
            bends[i] = max(-LARGEST_BEND, min(LARGEST_BEND, -speed * 0.085))
    return angles, bends


def _matrices(character, pose: Pose) -> dict[str, np.ndarray]:
    size = character.scale
    body = (translate(character.ground[0] + pose.dx, character.ground[1] + pose.dy)
            @ rotation(pose.rot) @ scaling(size * pose.sx, size * pose.sy)
            @ translate(-character.neck[0], -character.neck[1]))
    if pose.spin:
        body = about(apply(body, character.middle("head")), rotation(pose.spin)) @ body
    matrices = {"body": body}
    unknown = set(pose.layers) - set(character.cuts)
    if unknown:
        raise KeyError(f"{character.name} has no layer {sorted(unknown)}")
    for name in character.cuts:
        part = pose.layers.get(name)
        if part is None:
            matrices[name] = body
            continue
        pivot = part.pivot or character.middle(name)
        matrices[name] = (translate(part.dx, part.dy)
                          @ about(apply(body, pivot), rotation(part.rot))
                          @ body @ about(pivot, scaling(part.sx, part.sy)))
    return matrices


def render(character, scene: Callable[[float], Pose], count: int | None = None,
           only: Iterable[int] | None = None) -> list[Image.Image]:
    """The loop as RGBA frames, or only the frames with the given numbers."""
    count = count or character.frames
    layers = cut(character)
    poses = [scene(index / count) for index in range(count)]
    swings = [_follow(poses, +1), _follow(poses, -1)]
    frames = []
    for index in range(count) if only is None else only:
        pose = poses[index]
        matrices = _matrices(character, pose)
        canvas = Image.new("RGBA", (WORK, WORK))
        stage = Stage(ImageDraw.Draw(canvas), matrices, character.scale)
        for name in character.order:
            if name in pose.hidden:
                continue
            if name == "behind":
                for effect in pose.behind:
                    effect(stage)
            elif name == "antennas":
                wires = Image.new("RGBA", (2 * WORK, 2 * WORK))
                turn = pose.rot + pose.spin + pose.layers.get("head", Part()).rot
                extra = (pose.bend_left, pose.bend_right)
                for antenna, (angles, bends), bend in zip(character.antennas, swings, extra):
                    dx = antenna.root[0] - antenna.tip[0]
                    dy = antenna.root[1] - antenna.tip[1]
                    stage.tips.append((character.rod or _rod)(
                        ImageDraw.Draw(wires), apply(matrices["head"], antenna.root),
                        turn + math.degrees(math.atan2(dx, dy)) + angles[index],
                        bends[index] + bend,
                        math.hypot(dx, dy) * character.scale * character.reach, character.scale))
                canvas.alpha_composite(wires.resize((WORK, WORK), Image.LANCZOS))
            else:
                moved = warp(layers[name], matrices[name])
                if name in character.windows:
                    window = warp(_mask([character.windows[name]]), matrices["body"])
                    moved.putalpha(ImageChops.multiply(moved.getchannel("A"), window))
                canvas.alpha_composite(moved)
        for effect in pose.effects:
            effect(stage)
        for top, bottom, shift in pose.slices:
            box = (0, round(top * K), WORK, round(bottom * K))
            strip = canvas.crop(box)
            canvas.paste((0, 0, 0, 0), box)
            canvas.alpha_composite(ImageChops.offset(strip, round(shift * K), 0), box[:2])
        frames.append(outline(canvas))
    return frames

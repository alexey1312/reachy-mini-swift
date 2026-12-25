"""Tests for the sticker rig and for every scene. Run: `mise run stickers:test`."""

import dataclasses
import json
import math
import unittest
from concurrent.futures import ProcessPoolExecutor

import new_year
import numpy as np
import plain
import rig
from pack import CHARACTERS, DRAWN, SCENES
from PIL import Image
from reactions import REACTIONS, STARTS, moon
from scipy import ndimage

STILLS = sorted(path.stem for path in rig.ART.glob("*.png"))
MARGIN = 4
CATALOGUE = (rig.ART.parent.parent / "Apps/ReachyStickers/Resources/Stickers.xcassets"
             / "ReachyMini.stickerpack")


def alpha(image):
    return np.asarray(image.getchannel("A")).astype(int)


def margin(frame):
    left, top, right, bottom = frame.getchannel("A").getbbox()
    return min(left, top, rig.SIZE - right, rig.SIZE - bottom)


def largest(mask):
    """The number of pixels in the largest connected area."""
    labels, count = ndimage.label(mask, np.ones((3, 3)))
    return int(max(ndimage.sum(mask, labels, range(1, count + 1)))) if count else 0


def grey_patch(frame):
    """The largest area in the colour of the rim that is too thick to be the rim."""
    pixels = np.asarray(frame).astype(int)
    rim = (np.abs(pixels[..., :3] - np.array(rig.RIM)).max(axis=2) < 3) & (pixels[..., 3] > 250)
    deep = ndimage.distance_transform_edt(pixels[..., 3] > 128) > 4
    return largest(ndimage.binary_opening(rim & deep, np.ones((3, 3))))


def open_contour(layer):
    """The longest piece of the edge of a layer with no black line on it, in still pixels."""
    pixels = np.asarray(layer).astype(int)
    solid = pixels[..., 3] > 128
    edge = solid & ~ndimage.binary_erosion(solid, np.ones((3, 3)))
    light = np.where(solid, pixels[..., :3].mean(axis=2), 255)
    return largest(edge & (ndimage.minimum_filter(light, 9) > 100)) / rig.K


def step(before, after):
    """How much the picture changes between two frames."""
    one, two = (np.asarray(frame).astype(float) for frame in (before, after))
    return np.abs(one[..., :3] * one[..., 3:] - two[..., :3] * two[..., 3:]).mean() / 255


def measure(name):
    """One render of a loop and all that the tests ask about it."""
    frames = rig.render(CHARACTERS[name], SCENES[name])
    return {"margin": [margin(frame) for frame in frames],
            "grey": [grey_patch(frame) for frame in frames],
            "step": [step(frame, after) for frame, after in zip(frames, frames[1:] + frames[:1])]}


class InkTests(unittest.TestCase):
    def test_sixteen_stills(self):
        self.assertEqual(len(STILLS), 16)

    def test_outline_is_gone_and_ink_stays(self):
        for name in STILLS:
            with self.subTest(name):
                source = Image.open(rig.ART / f"{name}.png").convert("RGBA")
                ink = rig.ink(source)
                self.assertGreaterEqual(
                    ink.getchannel("A").getbbox()[1] - source.getchannel("A").getbbox()[1], 4
                )
                self.assertGreater((alpha(ink) > 100).sum(), 0.45 * (alpha(source) > 100).sum())


class RigTests(unittest.TestCase):
    def frames(self, name, pose):
        character = CHARACTERS[name]
        return rig.render(character, lambda t: pose, count=1)[0]

    def test_rest_pose_is_free_of_the_edge(self):
        for name in CHARACTERS:
            with self.subTest(name):
                self.assertGreaterEqual(margin(self.frames(name, rig.Pose())), MARGIN)

    def test_an_offset_layer_moves_and_the_head_does_not(self):
        rest = self.frames("rich", rig.Pose())
        lifted = self.frames("rich", rig.Pose(layers={"hat": rig.Part(dy=-60)}))
        lower = (0, 380, rig.SIZE, rig.SIZE)
        difference = np.abs(alpha(rest.crop(lower)) - alpha(lifted.crop(lower)))
        self.assertLess(difference.max(), 8)
        self.assertLess(lifted.getbbox()[1], rest.getbbox()[1] - 20)

    def test_every_layer_has_a_closed_contour(self):
        for name, character in CHARACTERS.items():
            for part, layer in rig.cut(character).items():
                with self.subTest(f"{name} {part}"):
                    limit = 30 if name == "hacker" else 15      # his glasses glow
                    self.assertLess(open_contour(layer), limit)

    def test_an_enclosed_gap_stays_transparent(self):
        lifted = self.frames("rich", rig.Pose(layers={"hat": rig.Part(dy=-90)}))
        column = alpha(lifted)[:, rig.SIZE // 2]
        inked = np.flatnonzero(column > 200)
        gap = column[inked[0] : inked[-1]]
        self.assertTrue((gap == 0).any())

    def test_a_plain_face_needs_no_still(self):
        frame = rig.render(plain.reaction("no such still"), lambda t: rig.Pose(), count=1)[0]
        self.assertGreaterEqual(margin(frame), MARGIN)
        pixels = np.asarray(frame).astype(int)
        dark = (pixels[..., :3].max(axis=2) < 60) & (pixels[..., 3] > 250)
        labels, count = ndimage.label(ndimage.binary_opening(dark, np.ones((25, 25))))
        self.assertEqual(count, 2)                              # the lenses
        top = np.flatnonzero(dark[:, rig.SIZE // 2])[0]         # the contour of the head
        for half in (dark[: top - 40, : rig.SIZE // 2], dark[: top - 40, rig.SIZE // 2 :]):
            self.assertGreater(largest(half), 500)              # an antenna

    def test_a_layer_that_is_not_there_is_an_error(self):
        with self.assertRaises(KeyError):
            self.frames("rich", rig.Pose(layers={"hatt": rig.Part(dy=-60)}))


def turn(before, after):
    """The angle between two rotations: a full turn is no difference."""
    return abs((after - before + 180) % 360 - 180)


def difference(before, after):
    """The largest change of any channel between two poses, in pixels or degrees."""
    changes = [turn(before.rot, after.rot), turn(before.spin, after.spin)]
    changes += [abs(getattr(before, name) - getattr(after, name))
                for name in ("dx", "dy", "left", "right", "bend_left", "bend_right")]
    changes += [100 * abs(getattr(before, name) - getattr(after, name)) for name in ("sx", "sy")]
    for name in {*before.layers, *after.layers}:
        one, two = (pose.layers.get(name, rig.Part()) for pose in (before, after))
        changes += [abs(one.dx - two.dx), abs(one.dy - two.dy), turn(one.rot, two.rot),
                    100 * abs(one.sx - two.sx), 100 * abs(one.sy - two.sy)]
    return max(changes)


def crossings(points):
    """The pairs of sides of a closed contour that cross each other."""
    def left(a, b, c):
        return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    sides = [side for side in zip(points, points[1:] + points[:1]) if math.dist(*side) > 1e-6]
    return [(i, j) for i, (a, b) in enumerate(sides) for j, (c, d) in enumerate(sides[:i])
            if left(a, b, c) * left(a, b, d) < -1e-6 and left(c, d, a) * left(c, d, b) < -1e-6]


class EffectTests(unittest.TestCase):
    def test_the_moon_is_one_clean_crescent(self):
        class Stage:
            def polygon(self, points, *_):
                self.points = points
        stage = Stage()
        moon((0, 0), 50)(stage)
        self.assertLess(max(math.hypot(*point) for point in stage.points), 50.01)
        self.assertEqual(crossings(stage.points), [])


class SceneTests(unittest.TestCase):
    def test_every_character_has_a_scene(self):
        self.assertEqual(set(SCENES), set(CHARACTERS))

    def test_a_reaction_ends_as_it_begins(self):
        """Its loop starts in the middle of its scene, so a jump at the end is not at the seam."""
        for name, (scene, _) in (STARTS | new_year.STARTS).items():
            with self.subTest(name):
                last, first = (rig.render(CHARACTERS[name], lambda t, at=at: scene(at), count=1)[0]
                               for at in (1 - 1e-6, 0.0))
                self.assertLess(step(last, first), 0.02)

    def test_loop_closes(self):
        for name, scene in SCENES.items():
            with self.subTest(name):
                self.assertLess(difference(scene(1 - 1e-6), scene(0.0)), 0.5)
                self.assertEqual(scene(1 - 1e-6).hidden, scene(0.0).hidden)

    def test_first_frame_wears_the_costume(self):
        for name in STILLS:
            scene = SCENES[name]
            with self.subTest(name):
                self.assertFalse(scene(0.0).hidden)
                for part in scene(0.0).layers.values():
                    self.assertLess(max(abs(part.dx), abs(part.dy), turn(part.rot, 0)), 0.5)

    def test_eight_reactions(self):
        self.assertEqual(set(REACTIONS), {"hello", "yes", "no", "thanks", "hooray", "hug", "sorry",
                                          "good-night"})

    def test_three_new_year_greetings(self):
        self.assertEqual(set(new_year.GREETINGS), {"santa-hat", "fir-tree", "sparklers"})
        self.assertEqual(set(DRAWN), {*REACTIONS, *new_year.GREETINGS})
        self.assertEqual(set(CHARACTERS), {*STILLS, *DRAWN})

    def test_a_reaction_starts_on_its_gesture(self):
        """The drawer shows the first frames: none is the neutral face, and no two are alike."""
        neutral = rig.render(plain.reaction("neutral"), lambda t: rig.Pose(), count=1)[0]
        firsts = {name: rig.render(CHARACTERS[name], SCENES[name], only=[0])[0] for name in DRAWN}
        for name, first in firsts.items():
            others = {**firsts, "neutral": neutral}
            del others[name]
            for other, frame in others.items():
                with self.subTest(f"{name} {other}"):
                    self.assertGreater(step(first, frame), 15)

    def test_loop_lasts_2_to_2_4_seconds(self):
        for name, character in CHARACTERS.items():
            with self.subTest(name):
                self.assertIn(character.frames, range(60, 73))

    def test_nothing_disappears_in_sight(self):
        for name, scene in SCENES.items():
            count = CHARACTERS[name].frames
            poses = [scene(index / count) for index in range(count)]
            for index, pose in enumerate(poses):
                if pose.hidden and not (poses[index - 1].hidden and poses[(index + 1) % count].hidden):
                    with self.subTest(name, frame=index):
                        shown = [dataclasses.replace(p, hidden=frozenset()) for p in poses]
                        with_all, without = (
                            rig.render(CHARACTERS[name], lambda t, p=p: p[round(t * count) % count],
                                       only=[index])[0] for p in (shown, poses))
                        # A line under the brim is left of him: 1. A head in sight is 6.
                        self.assertLess(step(with_all, without), 1.5)

    def test_the_magician_stays_under_his_hat(self):
        count = CHARACTERS["magician"].frames
        for index in range(count):
            pose = SCENES["magician"](index / count)
            matrices = rig._matrices(CHARACTERS["magician"], pose)
            for corner in ((165, 280), (270, 252), (374, 272)):
                with self.subTest(frame=index, corner=corner):
                    back = np.linalg.inv(matrices["hat"]) @ matrices["head"]
                    self.assertGreater(rig.apply(back, corner)[1], corner[1] - 14)


class LoopTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with ProcessPoolExecutor(max_workers=6) as pool:
            cls.loops = dict(zip(SCENES, pool.map(measure, SCENES)))

    def test_no_frame_touches_the_edge(self):
        for name, loop in self.loops.items():
            with self.subTest(name):
                closest = min(loop["margin"])
                self.assertGreaterEqual(closest, MARGIN, f"frame {loop['margin'].index(closest)}")

    def test_no_grey_patch_between_layers(self):
        for name, loop in self.loops.items():
            with self.subTest(name):
                self.assertEqual([i for i, area in enumerate(loop["grey"]) if area > 30], [])

    def test_the_picture_does_not_jump_at_the_seam(self):
        for name, loop in self.loops.items():
            with self.subTest(name):
                *steps, seam = loop["step"]
                self.assertLess(seam, 0.3 + 1.5 * max(steps[:4] + steps[-4:]))


class CatalogueTests(unittest.TestCase):
    """The committed iMessage catalogue holds every loop. `stickers:build` writes it."""

    def test_the_drawer_shows_the_reactions_first(self):
        listed = json.loads((CATALOGUE / "Contents.json").read_text())["stickers"]
        self.assertEqual([entry["filename"] for entry in listed],
                         [f"{name}.sticker" for name in (*DRAWN, *STILLS)])
        self.assertEqual({path.name for path in CATALOGUE.glob("*.sticker")},
                         {entry["filename"] for entry in listed})


if __name__ == "__main__":
    unittest.main()

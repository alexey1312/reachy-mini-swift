"""Tests for the sticker rig and for every scene. Run: `mise run stickers:test`."""

import unittest
from concurrent.futures import ProcessPoolExecutor

import numpy as np
import rig
from characters import CHARACTERS
from PIL import Image
from scenes import SCENES

STILLS = sorted(path.stem for path in rig.ART.glob("*.png"))
MARGIN = 4


def alpha(image):
    return np.asarray(image.getchannel("A")).astype(int)


def margin(frame):
    left, top, right, bottom = frame.getchannel("A").getbbox()
    return min(left, top, rig.SIZE - right, rig.SIZE - bottom)


def closest_to_the_edge(name):
    """The smallest margin of a loop, and the frame that has it."""
    margins = [margin(frame) for frame in rig.render(CHARACTERS[name], SCENES[name])]
    return min(margins), margins.index(min(margins))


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

    def test_an_enclosed_gap_stays_transparent(self):
        lifted = self.frames("rich", rig.Pose(layers={"hat": rig.Part(dy=-90)}))
        column = alpha(lifted)[:, rig.SIZE // 2]
        inked = np.flatnonzero(column > 200)
        gap = column[inked[0] : inked[-1]]
        self.assertTrue((gap == 0).any())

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


class SceneTests(unittest.TestCase):
    def test_every_character_has_a_scene(self):
        self.assertEqual(set(SCENES), set(CHARACTERS))

    def test_loop_closes(self):
        for name, scene in SCENES.items():
            with self.subTest(name):
                self.assertLess(difference(scene(1 - 1e-6), scene(0.0)), 0.5)
                self.assertEqual(scene(1 - 1e-6).hidden, scene(0.0).hidden)

    def test_first_frame_wears_the_costume(self):
        for name, scene in SCENES.items():
            with self.subTest(name):
                self.assertFalse(scene(0.0).hidden)
                for part in scene(0.0).layers.values():
                    self.assertLess(max(abs(part.dx), abs(part.dy), turn(part.rot, 0)), 0.5)

    def test_loop_lasts_2_to_2_4_seconds(self):
        for name, character in CHARACTERS.items():
            with self.subTest(name):
                self.assertIn(character.frames, range(60, 73))

    def test_no_frame_touches_the_edge(self):
        with ProcessPoolExecutor(max_workers=6) as pool:
            for name, (closest, frame) in zip(SCENES, pool.map(closest_to_the_edge, SCENES)):
                with self.subTest(name):
                    self.assertGreaterEqual(closest, MARGIN, f"frame {frame}")


if __name__ == "__main__":
    unittest.main()

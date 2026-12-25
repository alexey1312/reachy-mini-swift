"""Tests for the sticker rig and for every scene. Run: `mise run stickers:test`."""

import unittest

import numpy as np
import rig
from characters import CHARACTERS
from PIL import Image

STILLS = sorted(path.stem for path in rig.ART.glob("*.png"))
MARGIN = 4


def alpha(image):
    return np.asarray(image.getchannel("A")).astype(int)


def margin(frame):
    left, top, right, bottom = frame.getchannel("A").getbbox()
    return min(left, top, rig.SIZE - right, rig.SIZE - bottom)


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


if __name__ == "__main__":
    unittest.main()

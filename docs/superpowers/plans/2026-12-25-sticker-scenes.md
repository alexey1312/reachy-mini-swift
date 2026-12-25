# Sticker Scenes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the sixteen swaying sticker loops with sixteen short scenes, each with one readable reply.

**Architecture:** A cut-out rig takes the ink out of each flat PNG, cuts it into layers,
draws bendy antennas and draws the white outline again on each frame.
A scene is a pure function from loop time to a pose.
`build-stickers.py` stays the only step from WebM to the iMessage catalogue.

**Tech Stack:** Python 3 through the pinned `uv`, Pillow, NumPy, SciPy, `unittest`, ffmpeg (libvpx-vp9).

**Spec:** `docs/superpowers/specs/2026-12-25-live-reachy-design.md`, section "The stickers".
This plan is pull request 1 of 4. The face and the app come in later plans.

## Global Constraints

- iMessage: at most 500 000 bytes for each file. Telegram: at most 256 000 bytes, 512 × 512, 30 fps.
- Each loop lasts 2 to 2.4 s: 60 to 72 frames at 30 fps.
- Nothing touches the edge of the canvas: at least 4 px free at 512 px, on each side of each frame.
- A loop starts and ends on the pose that shows the costume best.
- The PNG names in the catalogue stay the same. The accessibility labels follow the scenes.
- The lenses do not blink, and there is no mouth.
- `Apps/ReachyStickers/Resources` is generated. A second `stickers:build` leaves the tree clean.

## Review Focus

- A loop that jumps at its seam: the last frame flows into the first one.
- A hat that leaves the head: the reader sees a finished head top, with no hole and no seam.
- A light layer (toque, astronaut helmet) on the blue bubble: the extraction keeps it whole.
- Two layers that overlap for a moment: no grey or white patch flashes between them.
- A sticker at 100 px: the reply is still readable on the first frame and at the event.

## Files

| File                                    | Responsibility                                                  |
| --------------------------------------- | --------------------------------------------------------------- |
| `art/stickers/animated/rig.py`          | Ink, layers, transforms, antennas, outline, keyframes, render   |
| `art/stickers/animated/characters.py`   | Polygons, head tops and antenna roots of the sixteen characters |
| `art/stickers/animated/scenes.py`       | Sixteen scenes and their effects                                |
| `art/stickers/animated/animate.py`      | Command line: render, check, encode                             |
| `art/stickers/animated/test_animate.py` | Tests                                                           |
| `art/stickers/animated/<name>.webm`     | Output. Replaces `<name>-<preset>.webm`                         |
| `Scripts/build-stickers.py`             | `CHARACTERS`: the new file names and motion words               |
| `Scripts/animate-requirements.txt`      | Pillow, NumPy and SciPy pins                                    |
| `mise.toml`                             | Tasks `stickers:animate` and `stickers:test`                    |

---

### Task 1: The rig

**Files:** Create `rig.py`, `characters.py` (jazzman, rich, student), `test_animate.py`, `Scripts/animate-requirements.txt`; modify `mise.toml`.

**Interfaces — produces:**

- `rig.ink(image: Image) -> Image` — the PNG without its baked outline.
- `characters.Character(name, layers: dict[str, list[Point]], order: list[str], head: list[Point], top: list[Point] | None, antennas: tuple[Antenna, Antenna], scale: float, frames: int)`.
  Points are in the 512 px space of the PNG. `order` lists the layers from back to front, with `"head"` in it.
- `rig.Pose(rot, dx, dy, sx, sy, left, right, layers: dict[str, Part], effects: list)`;
  `rig.Part(dx, dy, rot, sx, sy)`. Angles are in degrees, positive counter-clockwise. A default pose is the rest pose.
- `rig.render(character, scene: Callable[[float], Pose]) -> list[Image]` — RGBA frames at 512 px.
- `rig.key(t, keys)` — keyframes `(time, value, ease)`; eases `io`, `out`, `in`, `back`, `linear`.

- [ ] **Step 1: Write the failing tests** in `test_animate.py`

```python
class InkTests(unittest.TestCase):
    def test_outline_is_gone_and_ink_stays(self):
        for name in STILLS:                                  # all sixteen
            source, ink = still(name), rig.ink(still(name))
            box = ink.getchannel("A").getbbox()
            outer = source.getchannel("A").getbbox()
            self.assertGreaterEqual(box[1] - outer[1], 4, name)   # the outline was at least 4 px
            self.assertGreater(coverage(ink), 0.45 * coverage(source), name)

class RigTests(unittest.TestCase):
    def test_rest_pose_is_free_of_the_edge(self): ...        # margin(frame) >= 4
    def test_an_offset_layer_moves_and_the_head_does_not(self): ...
    def test_an_enclosed_gap_stays_transparent(self): ...    # hat 60 px up: centre of the gap has alpha 0
```

- [ ] **Step 2: Run** `./bin/mise run stickers:test`. Expected: `ModuleNotFoundError: rig`.
- [ ] **Step 3: Implement** the rig. The outline is a distance field at double resolution:
      white to 11.8 px, grey rim to 13.2 px. Fill only holes below 900 px² at 1024 px.
      Antennas follow their target as a spring (3.4 Hz, damping 0.33), and their bend is `-0.085 × velocity`, at most 55°.
- [ ] **Step 4: Run** the tests again. Expected: OK.
- [ ] **Step 5: Commit** `feat(stickers): cut the characters into layers`.

### Task 2: Three scenes and the command line

**Files:** Create `scenes.py`; replace `animate.py`; test `test_animate.py`.

**Interfaces — produces:** `scenes.SCENES: dict[str, Callable[[float], Pose]]`;
`animate.py [name …]` renders every named character, or all, and writes `<name>.webm`.
It exits with an error when a frame is under the 4 px margin or the file is over 256 000 bytes.

- [ ] **Step 1: Write the failing tests**, for each name in `SCENES`

```python
def test_loop_closes(self):          # pose at t=0 against t=1-1/frames: no channel jumps
    self.assertLess(distance(scene(0.0), scene(1 - 1e-6)), 0.5, name)
def test_first_frame_wears_the_costume(self):
    for part in scene(0.0).layers.values():
        self.assertEqual((round(part.dx), round(part.dy), round(part.rot) % 360), (0, 0, 0))
def test_duration(self): self.assertIn(CHARACTERS[name].frames, range(60, 73))
def test_no_frame_touches_the_edge(self): ...                # min margin over the loop >= 4
```

- [ ] **Step 2: Run** the tests. Expected: `ModuleNotFoundError: scenes`.
- [ ] **Step 3: Implement** jazzman, rich and student after the approved prototypes.
      Remove the seam on the jazzman's forehead and soften the glint in the monocle.
- [ ] **Step 4: Run** the tests and `animate.py jazzman rich student`. Expected: OK, three files under 256 000 bytes.
- [ ] **Step 5: Look** at a contact sheet of each loop, then **commit** `feat(stickers): give three characters a scene`.

### Tasks 3–6: The other thirteen scenes

Each task adds characters to `characters.py` and `scenes.py`.
The tests of Tasks 1 and 2 run over every name, so a new entry is under test at once.
For each task: add the entries, run `stickers:test`, render, look at a contact sheet at 512 px and at 100 px, commit.

| Task | Characters                           | Separate layers                                                     |
| ---- | ------------------------------------ | ------------------------------------------------------------------- |
| 3    | chef, cowboy, farmer, explorer       | toque; hat, bandana; hat with wheat; hat                            |
| 4    | magician, captain, doctor, fisherman | hat, cape; cap, bow tie; mirror with band, bow tie; hat, hook       |
| 5    | builder, plumber, hacker             | hard hat, screwdriver, plans; hard hat, wrench; beanie, visor, hood |
| 6    | astronaut, update-box                | helmet as one body; box front, box back, head                       |

The replies and the events are the table in the spec. Effects a scene draws: fish and splash, "z", "!", flash and stars,
water drops, glitch bars, glint.

### Task 7: The catalogue and the documents

**Files:** Modify `Scripts/build-stickers.py`, `Apps/ReachyStickers/AGENTS.md`, `art/stickers/animated/README.md`,
`art/stickers/README.md`; regenerate `Apps/ReachyStickers/Resources`; delete the sixteen old WebM files.

- [ ] **Step 1:** Point `CHARACTERS` to `<name>.webm` and write the new motion words, for example
      `("rich", …, "lifting its hat in greeting")`.
- [ ] **Step 2: Run** `./bin/mise run stickers:build` two times. Expected: every file under 500 000 bytes,
      at least 15 frames, and no change after the second run.
- [ ] **Step 3:** Rewrite the two animation documents for layers and scenes, and replace the measurement table.
      State the changes to Pollen's art, because the licence asks for it.
- [ ] **Step 4: Run** `./bin/mise run lint`, `./bin/mise run format-check` and `./bin/mise run build:app:ios`. Expected: success.
- [ ] **Step 5: Look** at the pack in Messages on a simulator, then **commit** `feat(stickers): ship the sixteen scenes`.

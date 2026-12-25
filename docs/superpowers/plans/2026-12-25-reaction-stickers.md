# Reaction Stickers Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add eight reactions without a costume to the sticker pack:
hello, yes, no, thanks, hooray, hug, sorry, good night.

**Architecture:** The rig of the sixteen characters renders them too.
A character can bring its own layers and its own antenna, so `rig.py` needs two small hooks.
`plain.py` draws the face of the app icon, and `reactions.py` holds the eight scenes.
The effects that both sets of scenes use move to `effects.py`.

**Tech Stack:** Python, Pillow, NumPy, SciPy, ffmpeg (VP9 with alpha), APNG.

**Spec:** `docs/superpowers/specs/2026-12-25-live-reachy-design.md`,
section "The stickers", the eight reactions.
The user chose the look and the gestures from moving pictures on 2026-12-25:
the face of the app icon with a black contour, and all eight gestures as shown.

## Global Constraints

- One pack: the eight go into `ReachyMini.stickerpack`, so it holds 24.
- A loop lasts 2 to 2.4 s at 30 fps, and it closes with no jump.
- Nothing comes closer than 4 px to the edge of the 512 px frame.
- iMessage: at most 500 000 bytes for each file. Telegram: at most 256 000 bytes.
- The lenses do not blink, and there is no mouth.
- A reply is readable at 100 px.
- A loop starts on its gesture, because the drawer and the chat show the first frame.
  With the neutral face there, all eight would look the same.
- The sixteen characters do not change: their WebM and PNG files stay byte-identical.
- The site does not name the reactions before people can install them.

## Review Focus

- The first frames of two reactions side by side in the drawer: each one is different.
- The order in the drawer: the eight are together, and not mixed with the characters by alphabet.
- Dark and light chat bubbles: no grey patch in a gap between an antenna and the head.
- A second `stickers:build`: the tree stays clean.
- `PACKS["animated"] = False`: a reaction has no still, and the script does not stop on it.

## Tasks

### Task 1: The face without a costume

**Files:** create `art/stickers/animated/effects.py`, `art/stickers/animated/plain.py`;
modify `rig.py`, `characters.py`, `scenes.py`, `test_animate.py`.

**Interfaces:**

- `Character.drawing: Callable[[], dict[str, Image.Image]] | None` — the layers of a character with no still.
- `Character.rod: Callable[[draw, root, angle, bend, length, thick], Point] | None` — its antenna.
- `plain.layers()`, `plain.rod(…)`, and `plain.reaction(name) -> Character`.
- `effects.py` exports the colours, `TAU`, `pulse`, `squash`, `polar` and each effect that `scenes.py` has now.

- [ ] Test first, in `RigTests`: `test_a_plain_face_needs_no_still`.
      It renders `plain.reaction("test")` at rest, and expects a margin of at least 4 px,
      two lenses (two large dark areas) and two antennas (ink above the head on both sides).
      Expected: an import error.
- [ ] Move the effects, add the two hooks, and write `plain.py` with the geometry of the approved prototype.
- [ ] Run `RigTests`. Expected: pass.
- [ ] Prove that the sixteen did not change: the frames of three characters are equal before and after.
- [ ] Commit.

### Task 2: The eight scenes

**Files:** create `art/stickers/animated/reactions.py`; modify `characters.py`, `scenes.py`, `test_animate.py`.

**Interfaces:** `reactions.REACTIONS: dict[str, Scene]`, with the keys
`hello`, `yes`, `no`, `thanks`, `hooray`, `hug`, `sorry`, `good-night`.
`scenes.SCENES` and `characters.CHARACTERS` hold 24 entries.

- [ ] Tests first: `test_eight_reactions`; `test_a_reaction_starts_on_its_gesture`
      (the first frame is far from the neutral face, and far from the first frame of each other reaction);
      `test_first_frame_wears_the_costume` keeps to the sixteen.
      The tests for the margin, the seam, the grey patches and the length run over all 24.
      Expected: fail, because there are no reactions.
- [ ] Write the scenes. Correct the margin of `hooray`, and keep the moon away from the antenna.
- [ ] Run `stickers:test`. Expected: pass. Look at the frames at 512 px and at 100 px.
- [ ] Commit.

### Task 3: The files and the pack

**Files:** modify `Scripts/build-stickers.py`; generate eight `.webm` and the catalogue.

- [ ] Find out how `actool` orders a pack, and put the eight together, before the characters.
- [ ] Run `stickers:animate` for the eight, then `stickers:build` twice.
      Expected: each file is under its limit, the second build changes nothing,
      and `git status` shows no change to the files of the sixteen.
- [ ] Run `build:app:ios`. Expected: the built pack holds 24 stickers, each with a label.
- [ ] Commit.

### Task 4: The documents

**Files:** `Apps/ReachyStickers/AGENTS.md`, `art/stickers/README.md`, `art/stickers/animated/README.md`,
`docs/release.md`, `docs/_data/site.json`.

- [ ] Correct each count, the size table, and the origin:
      the eight are this project's own drawing, and not Pollen's artwork.
- [ ] Add the reactions to `notReleased` for 0.8.3.
- [ ] Run `site:check` and `format-check`. Expected: pass.
- [ ] Commit.

## Closing checks

- `stickers:test`, `site:check`, `format-check`, `build:app:ios`.

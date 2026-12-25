# Face in Other Places Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Put Reachy's face on the Robot tab, the search, the end of the first run and four empty lists,
and add the small transitions.

**Architecture:** `ReachyFace` and `ReachyFaceState` exist (pull request 297).
Each place gets a small view that asks `ReachyFaceState` for a pose.
The transitions are native SwiftUI modifiers beside the values that change.

**Tech Stack:** SwiftUI, swift-testing, Prefire snapshots.

**Spec:** `docs/superpowers/specs/2026-12-25-live-reachy-design.md`,
sections "Where the face appears", items 2 to 5, and "Small transitions".
The user chose the places from pictures on 2026-12-25:
the Link row on the Robot tab, and the "Searching…" row on the connect gate.

## Global Constraints

- The face claims only what the session reports.
- The Robot tab: 44 pt, in the Link row, in every state of the row.
- The search: 44 pt, in the "Searching…" row, and only there.
  The 10 s heartbeat of the candidate sweep must not mount, unmount or restart it.
- The end of the first run: `happy`, one time, with a `.success` haptic.
  A robot that is not awake there gets `neutral` and no haptic.
- Four empty lists get the still `neutral` pose: "No moves" on Moves and on Emotions,
  "No apps installed" and "Nothing to show" on Apps.
  A failure, a filter, a search and a relay limit keep their symbols.
- The wheel lights the sector that plays, from the robot's answer to the end of the move.
  When the sector is unknown, nothing lights.
- The latency number does not animate.
- No new strings.

## Review Focus

- A move from another library with the name of an emotion: no sector lights.
- A move that this app did not start: it has no name, and no sector lights.
- A lit sector in the dark appearance: the name of the family stays readable.
- The sweep's `idle → handshaking → idle`: the searching face keeps its identity.
- Reduce Motion: a new transcript row does not move up.

## Tasks

### Task 1: The face in its places

**Files:** create `Sources/ReachyUI/RobotStatusFace.swift`, `Sources/ReachyUI/EmptyListView.swift`;
modify `RobotScreen.swift`, `Connect/NetworkRobotsSection.swift`, `FirstRun/FirstRunWelcomeSteps.swift`,
`MovesScreen.swift`, `Emotions/EmotionWheelScreen.swift`, `Apps/AppStoreEmptyState.swift`, `ReachyFaceState.swift`.

**Produces:** `ReachyFaceState.firstRunEndPose(session:) -> ReachyFacePose`,
`EmptyListView(_ title: LocalizedStringResource, description: LocalizedStringResource? = nil)`.

- [ ] Test `firstRunEnd`: awake gives `.happy`, disabled motors and no status give `.neutral`. See it fail.
- [ ] Implement, then `./bin/mise run test:filter ReachyFace` passes.
- [ ] Add the preview "First run — done, robot asleep".

### Task 2: The sector that plays

**Files:** modify `Emotions/EmotionCatalogue.swift`, `EmotionWheel.swift`, `EmotionWheelScreen.swift`;
test `EmotionWheelTests.swift`.

**Produces:** `EmotionCatalogue.cell(playing: RobotSession.MovePlayback?) -> EmotionCell?`,
`EmotionWheel.playing: EmotionCell?`.

- [ ] Test `cell(playing:)`: an emotion gives its cell; a gesture, a move of another library,
      an unnamed move and no move give nil. See it fail.
- [ ] Implement, then `./bin/mise run test:filter EmotionWheel` passes.

### Task 3: The other transitions

**Files:** modify `RobotScreen.swift`, `Conversation/ConversationControlBar.swift`, `Apps/RunningAppDockContent.swift`,
`CameraViewport.swift`, `AudioSettingsSection.swift`, `FirstRun/FirstRunHearingSteps.swift`,
`Conversation/ConversationTranscriptList.swift`.

- [ ] "Your robot heard you" fades in with its check mark.
- [ ] The volume percentage uses `contentTransition(.numericText())`.
- [ ] The microphone and Wake symbols use `.contentTransition(.symbolEffect(.replace))`.
- [ ] A new transcript row moves up 8 pt and fades in. With Reduce Motion it only fades in.
- [ ] Update `Sources/ReachyUI/AGENTS.md`.

## Closing checks

- [ ] `mise run lint`, `format-check`, `test`, `build:app`, `build:app:ios`: all exit 0.
- [ ] Full snapshot run. Only these move: `Robot —`, `Connection —` with the "Searching…" row,
      `First run — done`, the four empty lists, `Emotions — playing`, and the root captures that show them.
      Look at each sheet, copy the captures over the references, and run again.

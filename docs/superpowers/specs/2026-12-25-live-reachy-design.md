# Live Reachy — design

Status: approved by the user on 2026-12-25.
Date: 2026-12-25.

## Why

The app controls an expressive robot,
and its screens tell the state of that robot in words and system symbols.
The reader asked for an app that is a little more alive.
The sticker animations are dull for the same reason: nothing happens in them.

## Goals

- One face, drawn from the app icon, shows what the robot does now.
- Each sticker is a short scene with one readable reply.
- Each animation has a still pose that carries the same meaning.

## Non-goals

- No new screens, no new tabs, no change of navigation.
- No change of the six themes.
- No sound.

This work fails if the face shows a state that the robot is not in,
or if it moves with no change of state or sound to show.

## Approaches

| Approach                    | Gives                                       | Costs                                      |
| --------------------------- | ------------------------------------------- | ------------------------------------------ |
| A. Motion only              | Smooth symbol changes, a larger sound meter | Almost no character                        |
| **B. Live Reachy (chosen)** | A, and a face with a pose for each state    | One new component and its previews         |
| C. Pollen characters        | Decorated pictures                          | Still pictures that say nothing of a state |

The user chose B on 2026-12-25.
For the stickers there are two approaches:
a larger motion of the same picture, or a scene with separate layers.
The user chose the scene on 2026-12-25.

## The face

`ReachyFace` is a SwiftUI view in `Sources/ReachyDesign`.
It takes a pose and an optional sound level, and it knows nothing about robots.
Paths draw it, with the geometry of `Scripts/render-app-icon/Geometry.swift`.
The disc behind it takes the gradient of the current theme.

The lenses do not blink and there is no mouth.
The head and the two antennas carry all of the expression, as on the robot.

| Pose        | Head           | Antennas         | Motion                          |
| ----------- | -------------- | ---------------- | ------------------------------- |
| `neutral`   | Level          | At rest          | None. It claims nothing         |
| `asleep`    | Low            | Down             | None                            |
| `waking`    | Low            | Lift and fall    | Slow, repeats                   |
| `settling`  | Half low       | Half down        | None                            |
| `ready`     | Level          | Up               | None                            |
| `listening` | Tilted         | Forward          | Follows the user's sound level  |
| `thinking`  | Turned up      | One up, one down | Antennas only, slow, repeats    |
| `speaking`  | Level          | Apart            | Follows the robot's sound level |
| `moving`    | Sways          | Swing            | Repeats                         |
| `searching` | Left and right | Forward          | Slow, repeats                   |
| `happy`     | One jump       | Up and apart     | One time, 1.2 s                 |
| `lost`      | Level          | Low              | None                            |

A repeated motion stops when the view leaves the screen.
With Reduce Motion, and in `reachyPreviewMode`, the view draws the still pose.
A pose then changes at once.

VoiceOver does not read the face: the text beside it already gives the state.

## Where the state comes from

A mapping in `ReachyUI` turns the session into a pose.
It is a pure function with unit tests.
The first matching row wins.

| Condition                                                         | Pose                               |
| ----------------------------------------------------------------- | ---------------------------------- |
| The connection is `.unreachable`, or the backend reports an error | `lost`                             |
| No status yet                                                     | `neutral`                          |
| `powerTransition` is `startingBackend` or `wakingUp`              | `waking`                           |
| `powerTransition` is `goingToSleep` or `stoppingBackend`          | `settling`                         |
| The backend does not run, or the motors are disabled              | `asleep`                           |
| The motors are in gravity compensation                            | `neutral`                          |
| A conversation is live and its turn is known                      | The pose of its `ConversationTurn` |
| A conversation is live and its turn is nil or `.unknown`          | `neutral`                          |
| `currentMove` is set                                              | `moving`                           |
| Another app or a teleop surface has the robot                     | `neutral`                          |
| Anything else                                                     | `ready`                            |

The session sets `powerTransition` on the tap, before the robot answers.
So `waking` and `settling` say only that the app waits.
The head rises when the status says that the robot is awake,
and goes down when the status says that it is not.
A request that fails returns the face to the pose before it.

`ConversationModel.turn` is nil until the app reports a turn,
and the face does not invent one.

Two poses are outside the table, and the screen gives them:
`searching` on the connect gate, and `happy` at the end of the first run.

## Where the face appears

1. **Conversation.** A strip above the transcript, always mounted, 64 pt high.
   The control bar keeps its geometry and its state line.
   The empty-state symbols of this screen stay, so there is one face and not two.
   When the conversation is not live, the face is `neutral`.
2. **Robot tab.** Small, in the status section.
   The floating 3D window is often on the same screen, so the face stays small.
3. **Search for a robot.** `searching` on the connect gate, in a slot of fixed size.
   The 10 s heartbeat of the candidate sweep must not mount, unmount or restart it.
4. **End of the first run.** `happy`, one time, with a `.success` haptic.
   A robot that is not awake there gets `neutral` and no haptic, because the reader skipped its steps.
5. **Four empty lists.** The still `neutral` pose in place of the grey symbol:
   "No moves" on Moves and on Emotions, "No apps installed" and "Nothing to show" on Apps.
   A failure, a filter, a search and a relay limit keep their symbols.

The Live tab has no face, because it shows the robot.
Settings, logs, files, recovery, errors and Power off have none either.

## Small transitions

- The emotion wheel lights the sector that plays, from the robot's answer to the end of the move.
  When the sector is unknown, nothing lights.
- “Your robot heard you” on the microphone step fades in with its check mark.
- The volume percentage uses `contentTransition(.numericText())`.
- The microphone and Wake symbols use `.contentTransition(.symbolEffect(.replace))`.
- A new transcript row moves up 8 pt and fades in.

The latency number does not animate, because it changes all the time.

## The stickers

- Each character becomes layers: head, hat, props. The antennas are drawn, and they bend.
- The ink comes from the repository PNG:
  a flood fill from outside removes the baked white outline.
  This works for all sixteen files (checked on 2026-12-25),
  so the missing `update-box-ink.png` is not necessary.
- `animate.py` draws the white outline again on each frame.
  This removes the cut antenna tips and the ragged edge.
- Each loop lasts 2 to 2.4 s and tells one thing: preparation, event, pause, return.
- A loop starts and ends on the pose that shows the costume best.
- Nothing touches the edge of the canvas.
- One source serves both packs: 500 000 bytes for iMessage and 256 000 bytes for Telegram.
- The file names in the catalogue stay the same.
  The accessibility labels in `Scripts/build-stickers.py` change with the scenes.

| Character | Reply            | Scene                                                     |
| --------- | ---------------- | --------------------------------------------------------- |
| Jazzman   | "In the groove"  | Rocks to the beat; on the fourth beat the hat does a flip |
| Rich man  | "My respects"    | Lifts the top hat; the monocle glints                     |
| Student   | "Hooray!"        | Crouches and jumps; the cap flies up in confetti          |
| Chef      | "Ha-ha"          | Laughs; the toque folds like an accordion                 |
| Magician  | "Ta-da!"         | The hat covers all of him; a flash; he jumps out          |
| Fisherman | "A bite!"        | An antenna bends like a rod; a fish jumps out             |
| Farmer    | "Taking a break" | The hat slides over the lenses; he dozes and starts       |
| Cowboy    | "Yee-haw!"       | Spins the hat on an antenna and catches it on his head    |
| Explorer  | "Found it!"      | Looks left and right, stops, antennas up, "!"             |
| Doctor    | "Let me look"    | The mirror comes down, glints, and he nods                |
| Captain   | "Aye!"           | Rolls with the sea, levels, salutes with an antenna       |
| Astronaut | "Lift-off"       | Crouches, rises and turns over slowly                     |
| Hacker    | "Done"           | Symbols run over the lenses, a glitch, a calm nod         |
| Builder   | "On it"          | Throws the screwdriver and catches it; the hard hat hops  |
| Plumber   | "Fixed"          | Water sprays, one turn of the wrench, silence             |
| Box       | "Surprise!"      | The box shakes, a pause, he springs out                   |

Eight reactions without a costume follow later, with the drawing of the approved face:
hello, yes, no, thanks, hooray, hug, sorry, good night.

Prototypes of the jazzman, the rich man and the student
are on <https://claude.ai/artifact/Cxhh3seBQH4MrhXZPvpVfH>, not in the repository.
They measure 361, 439 and 393 KB for iMessage, and 213, 241 and 205 KB for Telegram.
The characters are smaller than now, because a hat needs room to fly.

## Tests

- Unit tests for each row of the mapping table and for their order.
- A preview for each pose, and new references for each screen that changes.
- A check in `animate.py` that fails when a frame touches the edge of the canvas.
- On a device: smoothness, glass, haptics and Reduce Motion.

## Order of work

Each item is a separate pull request.

1. New sticker scenes, which also fix the clipped tips.
2. `ReachyFace`, the mapping and the Conversation screen.
3. The other places and the small transitions.
4. The eight reactions.

## Left to the builder

- Spring constants and exact angles.
- The way to store the layer masks of the sixteen characters.
- The exact props of a scene, when the reply stays readable at 100 px.

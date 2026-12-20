# Review and publication notes

## Project Context

|                 |                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                             |
| --------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Robot API       | `http://<robot>:8000/api`, OpenAPI 3.1 spec committed at `Sources/ReachyKit/openapi.json`                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| State stream    | WebSocket `/api/state/ws/full`, 10 Hz by default (not in the OpenAPI spec — hand-written client)                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                            |
| Upstream        | `pollen-robotics/reachy-mini-desktop-app` + `pollen-robotics/reachy_mini` — **specification only, never copy code**                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| Packages        | `ReachyKit` (transport + domain) → `ReachyMedia` (WebRTC) / `ReachyScene` (RealityKit) → `ReachyUI` → `Apps/`. `ReachyDesign` (tokens + the `ReachySurface` facade) sits under everything on nothing at all — SwiftUI and no more — and is linked by both `ReachyUI` and `ReachyWidgetUI`; see `Sources/ReachyDesign/AGENTS.md`. `ReachyWidgetUI` sits under `ReachyUI` on `ReachyKit` alone — the widget's views and the App Intents the app and the extension share, plus `AppArtwork`, which the store rows draw too. It must **not** gain a `ReachyMedia` dependency: a widget process woken for a moment cannot afford to link WebRTC. That is what fixes the arrow's direction — anything both surfaces draw moves down into it, never the other way. |
| Teleop          | `ReachyTeleop` holds the pad's mapping, the game controller and `TeleopDriver`, and no view. It sits under `ReachyUI` on `ReachyKit` and `ReachyDesign`, and the TV app (`Apps/ReachyTV`) links it without ReachyUI, which does not compile for tvOS. See `Sources/ReachyTeleop/AGENTS.md` and `docs/research/tvos.md`.                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| SSH             | `ReachySSH` (SFTP via Citadel) sits beside `ReachyKit`, not inside it, and `ReachyUI` links it. The reason is the widget: `ReachyWidgetUI` depends on `ReachyKit`, so SSH there would drag SwiftNIO into a process woken for a moment to draw two lines of text — the `ReachyMedia` argument again. It knows nothing about robots; host, port and credentials arrive as values. Read `Sources/ReachySSH/AGENTS.md` before touching it: Citadel needs a retroactive `Sendable` on `SSHClient`, a shared event loop group, and one SFTP session per connection, and each of those was measured rather than guessed.                                                                                                                                           |
| Off to the side | `HuggingFaceAuth` — this app's own HF session (sign-in, Keychain, renewal). Nothing in it knows what a robot is, and `ReachyKit` does **not** depend on it: a token reaches the robot as a value the UI passes in. `ReachyTestSupport` holds stubs shared by the test targets and is deliberately not a product.                                                                                                                                                                                                                                                                                                                                                                                                                                            |

## Project Rules

1. **Upstream is a spec, not a source.** Read the Pollen repos to learn behavior; do not port their code.
2. **Safety lives in the daemon.** All robot commands go through the daemon API. Never duplicate or bypass motion
   limits, gravity compensation, or collision checks client-side.
3. **Version handshake first.** Read the daemon version on connect; unknown JSON fields must not break decoding.
4. **Robot identity ≠ IP.** Identify robots by stable identity (robot name / hardware id from the daemon), never by
   address (one robot can appear at several addresses — upstream issue #269).
5. **URLs via `URLComponents` only** — bare string interpolation breaks on IPv6 literals. Drop `fe80::` link-local
   addresses unless carrying a zone ID.
6. **Conventional commits** — enforced by the commit-msg hook. The pre-commit hook stages _every_ modified `*.swift`
   and `*.md` (`stage` in `hk.pkl`), not only what you `git add` — separate unrelated edits with
   `git stash push <paths>` first, or they land in one commit. Only those two extensions: `.py`, `.json`, fixtures
   and hook scripts need an explicit `git add`, and a commit with nothing staged fails before the hook runs.
7. **Tests wait on conditions, not durations.** A fixed `Task.sleep` before an assertion is a CI flake waiting to
   happen: the suites are `@MainActor` and a loaded runner starves them. Poll the condition, and give an injected
   timeout headroom its deadline cannot cut short. **But where two paths end in the _same_ error and differ only in
   how long they take** — two timeout budgets, a retry against a first try — the error alone proves nothing: the
   wrong branch throws the very same thing, just later, and the suite passes green with only `test_time` quietly
   grown. There the duration _is_ the assertion. Measure a `ContinuousClock` span and bound it loosely enough that a
   loaded runner cannot cross it — separating milliseconds from tens of seconds leaves room to spare
   (`RemoteControlChannelTests.expectTimeout`). Mutate the branch and watch it go red before trusting it.
8. **A new screen ships with its previews.** Every screen, and every state a user can land in, gets a `#Preview`
   under `Sources/ReachyUI/Previews` and a recorded reference — `mise run test:snapshots:record`, then `git add` the
   PNGs, which no hook stages for you. A state that needs a live robot to reach is the one most worth capturing: add
   the injection seam (`Sources/ReachyUI/AGENTS.md`) rather than leave the state uncovered. Say so explicitly when
   something is deliberately not covered, as `SceneViewport.ready` is. `--parallel` also runs _suites_ concurrently, and `.serialized`
   orders only within one — a harness holding shared global state passes until a second suite uses it
   (`StubURLProtocol` binds stubs to their session for exactly this reason). Give async transport tests
   `.timeLimit(.minutes(1))`, or one hang stalls the whole run.
9. **Every string a user reads goes through `.reachy(_:)`.** A bare `Text("Connect")` is a bug, and a silent one:
   inside a library target a `LocalizedStringKey` resolves against `Bundle.main`, so it renders perfectly in English
   and can never be translated. Two spellings, and which one applies is decided by the type, not by taste:
   - **`.reachy("…")`** wherever SwiftUI takes a `LocalizedStringResource` — `Text`, `Button`, `Label`, `Section`,
     `LabeledContent`, `Toggle`, `Picker`, `TextField`, `ContentUnavailableView`, `navigationTitle`, `alert`,
     `accessibilityLabel`. This is the default; reach for it first.
   - **`String(localized: .reachy("…"))`** only where the value has to _stay_ a `String`: a model property a test
     asserts on, or a slot that also holds runtime text the robot sent (`RunningAppCaption.description` inlines a
     traceback, `.unknown(state)` carries the daemon's own word). Resolving early is the price of sharing the slot.

   Exempt, and only these: log lines, fixtures, identifiers, format strings, and the App Intents metadata — see
   `Sources/ReachyDesign/AGENTS.md` for why the last one is not an oversight. **Never show `String(describing:)` of a
   domain enum**; give it a caption type beside the screen, as `DaemonStateCaption` and `RunningAppCaption` do.
   Layout stays direction-relative too: `leading`/`trailing`, never `left`/`right`, and the mirroring SF Symbols
   (`chevron.forward`, `arrow.up.forward.square`) rather than the absolute ones, so a right-to-left language needs no
   second pass. `JoystickPad` keeps `.left`/`.right` on purpose — those are the robot's directions, not the reader's.
10. **A repeated visual value names a token or role; a one-off stays native and local.** Add a token at the second
    independent consumer, not when one component gains a second host. Existing roles may be composed with native
    modifiers (`Typography.detail.weight(.medium)`) instead of multiplying aliases. Optical literals carry a short
    reason when their value is otherwise surprising.

    Shared surface and chrome behavior belongs in `ReachyDesign`; a one-off platform API keeps its availability
    check beside its caller and moves only when another caller needs the same behavior. Glass still gets measured on
    device: it is invisible headless, renders content vibrantly, and stays light in dark references.

    After visual work, run the narrow greps below. Name the directories — a bare `Apps` walks into DerivedData:

    ```bash
    set -- Sources/ReachyUI Sources/ReachyWidgetUI Sources/ReachyDesign Apps/ReachyMini Apps/ReachyWidget
    grep -rn --include='*.swift' -B1 '\.font(\.' "$@"            # raw fonts
    grep -rn --include='*.swift' -B1 -E '\.(foregroundStyle|tint|fill|background)\(\s*\.(red|orange|green|white|black)' "$@"
    grep -rn --include='*.swift' -E '\.padding\((\.[a-z]+, )?[0-9]+\)|spacing: [0-9]+' "$@"
    ```

11. **JSON goes through `JSONCodec`.** `.daemon` for what the robot said, `.web` for Hugging Face, `.stored` for what
    this app wrote — and `.stored` may not change without a schema bump, because records from shipped builds are on
    disk. A `JSONDecoder()` under `Sources/` outside `ReachyJSON` is a SwiftLint error; the rule does not reach
    `Tests/`, so a fixture there may still name one — and a test that decodes a daemon payload through a bare
    `JSONDecoder()` never exercises the date rule and proves nothing about the production path. Two sanctioned
    exceptions carry their reason in the code: `SetTargetClient` and `ReachyKitError`.

## Detailed Rules

Consult `.claude/rules/` when working in the matching area:

| File                          | When to consult                          |
| ----------------------------- | ---------------------------------------- |
| `.claude/rules/daemon-api.md` | Endpoints, WebSockets, timeouts, jobs    |
| `.claude/rules/networking.md` | Discovery, ATS, Local Network permission |

Skills are in `.claude/skills`, and that directory is the one source.
`.agents/skills` is a symlink to it, for a tool that reads skills from `.agents`,
as `CLAUDE.md` is a symlink to `AGENTS.md`.
Add or change a skill in `.claude/skills` only.

Per-target notes live beside the code:
`Sources/{ReachyKit,ReachyMedia,ReachyUI,ReachyScene,ReachyDesign,ReachyWidgetUI,ReachyKeychain,ReachyTeleop,ReachyIntrospection}/AGENTS.md`
and `Apps/ReachyStickers/AGENTS.md`
(`CLAUDE.md` is a symlink to it).
**`ReachyKeychain/AGENTS.md` owns every `SecItem` call** —
the macOS data protection keychain, the access group that keeps the widget out,
and the move out of the file-based keychain.
Read it before you touch a stored credential.
**`Apps/ReachyStickers/AGENTS.md` owns the iMessage sticker pack** —
Apple's 500 KB per-sticker ceiling and what actually buys the margin back,
the two catalogue spellings of which Tuist silently drops one,
and why there is one Messages extension and there cannot be two.
Read it before touching `art/stickers`, the generator, or the pack's target. **`ReachyMedia/AGENTS.md` owns the audio-session handover and the
LiveCommunicationKit call framing (#78)** — read it before touching `AVAudioSession`, `RTCAudioSession`
or anything named `Call*`. **`ReachyDesign/AGENTS.md` is the design system's entire rulebook** — the tokens,
the `SurfaceRole` facade, the four things glass does headless, what a dark reference proves and what it does not, and
the localization catalogue. Read it before any visual change, not after one moved a reference.
Background reading: `docs/adr/` for accepted decisions, `docs/research/webrtc.md` for 8443 signaling quirks, and
`docs/research/ios-27.md` for the Xcode 27 move — what was measured, why `@ContentBuilder` is not an adoption task,
and the audit of what iOS 27 still asks of this app.
`docs/research/visionos.md` is the visionOS app, `Apps/ReachyVision`:
what visionOS refuses, why it is a target of its own, and what only a headset can check.
No CI job builds it, so a change to `Sources/` that visionOS also compiles needs the local
`xcodebuild -workspace Apps/ReachyMiniApps.xcworkspace -scheme ReachyVision -destination 'generic/platform=visionOS Simulator' build`.
`docs/research/accessories.md` is Pollen's NFC hats and Hoverboard base:
what upstream has written for each, what this app would add, and when to start.

**`docs/` is also the GitHub Pages root**, served at `https://alexey1312.github.io/reachy-mini-swift/` by Pages' own
Jekyll (Settings → Pages → Deploy from a branch → `main` → `/docs`). There is no workflow, no mise task and no Ruby
pin — nothing in CI builds it, and none of the five macOS slots is touched. The site is `_config.yml`, `_layouts/`,
`index.html`, `assets/site.css` and the two markdown pages `privacy.md` / `support.md`; `media/` and `privacy.md` are
shared with the README and with App Store Connect rather than copied, which is the whole reason the site lives here
instead of in a `site/` directory of its own. Four things follow from that:

- **`exclude` in `_config.yml` is a denylist.** `adr/`, `research/`, `superpowers/` and `release.md` are kept out of
  the built site; a new file _inside_ those directories is excluded for free, but a new **top-level** `docs/*.md`
  becomes a public marketing page unless it is added to that list.
- **Every page sits at the same depth and every path is relative** — `index.html`, `privacy.html`, `support.html`, all
  flat `permalink`s. That is what keeps one set of hrefs valid from disk, under `jekyll serve`, and under the
  `/reachy-mini-swift` baseurl. A nested page would need `relative_url` on every link instead.
- **The palette is `ReachyTheme.graphite`**, hand-copied into `assets/site.css` (accent `#3E4757` / `#A9B6CC`, the
  icon's own gradient stops `#9AA6B8` → `#3E4757`). It is a third hand-kept copy alongside the colour and icon
  scripts, and no test checks it.
- **Marketing, support and privacy URLs in `metadata/` point at this site**, so it must be live before
  `asc metadata push` runs — review fails on a 404 privacy URL. `docs/privacy.md` keeps resolving at its github.com
  blob URL too, which is what the previously-pushed value points at.

Local preview needs Ruby, which is deliberately not pinned: use
`docker run --rm -v "$PWD/docs":/srv/jekyll -p 4000:4000 jekyll/jekyll:4 jekyll serve --baseurl /reachy-mini-swift`,
or point Pages at a feature branch — deploy-from-branch accepts any branch, so a site change is reviewable before it
is merged.

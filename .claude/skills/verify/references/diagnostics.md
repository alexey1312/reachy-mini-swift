# Diagnostics

**The app binary is driven by Maestro flows in `Apps/Maestro`, and there is no XCTest bundle in this repository at
all** — every suite is swift-testing, and the one XCUITest bundle that used to sit at `Apps/ReachyMiniUITests` was
replaced by those flows (ADR 0005). Four things about that are worth knowing before touching them.

- **Maestro drives an _installed_ app, so a run is a build and an install and a run**, not one `xcodebuild test`.
  That split is the whole point: `test:flows` re-runs the flows against the app already on the simulator in
  **13 s** where an edit to the old `SmokeTests.swift` cost a full Swift compile. `test:smoke` does the build first.
  All three go through `Scripts/maestro-sim.sh`, which resolves the simulator name to the UDID `maestro --device`
  needs — a simulator booted by name is the one thing `simctl` will not hand back by name.
- **The simulator's language is pinned by `simctl`, and that replaces `-testLanguage en -testRegion US`.** Maestro
  has no equivalent flag for a device it did not start itself. Every selector in the flows is visible English text,
  so a simulator sitting in another language misses all of them — and reports each one as an assertion that is
  false, never as an untranslated string. Found on a machine whose `iPhone 17 Pro` was at `ru-KZ`, where the
  screenshot came back in Russian and read as a broken selector.
- **`launchApp: arguments:` is a key/value map and the quoting is load-bearing.** Maestro prefixes a `-` to any key
  whose value is not a Boolean and which does not already carry one, then passes key and value to `simctl launch`
  as two argv entries (`IOSLaunchArguments.kt`). A Boolean value is passed through untouched, so
  `"--reachy-smoke": true` reaches argv verbatim and `ReachyMiniApp.swift`'s `arguments.contains("--reachy-smoke")`
  fires exactly as it did under XCUITest — no Swift change was needed. Written unquoted as `reachy-smoke: true` the
  app sees the bare word, the seam does not fire, and it starts Bonjour on a runner while the flow still passes.
- **The simulator boots alongside the build, not before it, and that ordering is worth three minutes.** Waiting on
  `simctl bootstatus` up front spends the boot; running it after `xcodebuild build` hides it under work that has to
  happen anyway. Measured on CI: `bootstatus` cost **95 s** and the language pin another **87 s** when both ran
  against a cold simulator, against ~0 s each once a six-minute compile had gone first — `simctl spawn` on a
  still-booting device is slow in a way it never is locally. Maestro's own driver startup is a further **~51 s** on
  CI (~21 s warm locally), and that one is a fixed tax: it is the difference between the `maestro (driver+flows)`
  timing and the flow duration Maestro prints.
- **The slim step and the flows share one simulator variable, and that is load-bearing.** `Scripts/simslim.sh` and
  `Scripts/maestro-sim.sh` both resolve `REACHY_SNAPSHOT_SIM`. They briefly did not — the flows read a
  `REACHY_SMOKE_SIM` with the same default — and a pair like that reads as working right up until somebody
  overrides one, at which point CI slims one simulator and runs the flows on another, with nothing failing.
  `simslim.sh` also drops `--preserve-boot-state` on a runner so the device it slimmed stays booted for the flows;
  `maestro-sim.sh` still boots defensively, because the CI step is best-effort and nothing slims a laptop.
- **`simslim` does not affect any of this — measured, not assumed.** Both tasks pass on a **170/170** fully slimmed
  `iPhone 17 Pro`, at flow and driver timings indistinguishable from a stock one (13 s / 32–36 s either way). That is
  consistent with what slimming leaves alone: the flows are HTTP and Bonjour, and the allowlist carries no
  `mDNSResponder`, `configd` or `networkd`. A widget or Control Centre flow would be a different question, since
  `widgets` disables `PosterBoard` and `chronod`.
- **A control is selected by identifier; what has none is still selected by text, with no element-type filter.**
  `AccessibilityID` (`Sources/ReachyUI/AccessibilityID.swift`) names the connect gate's five controls,
  the flows select them with `id:`,
  and `MaestroFlowIdentifierTests` fails when the YAML and the enum disagree in either direction.
  The ambiguity it settled was real: the screen's title is also "Connect", so `tapOn: "Connect"` matched two elements.
  Three things about placing one, each measured with `maestro hierarchy`:
  - **An identifier on a container reaches every element inside it and overrides theirs.**
    On a `DisclosureGroup` it relabelled `Start the simulator` as `connect.developer`,
    so the Developer one sits on the group's `Label` instead,
    where it only spreads across that one row.
  - **A tab bar button cannot carry one.** `TabContent.accessibilityIdentifier` exists and does not reach the button:
    the only identifier that surfaces there is the SF Symbol's name (`figure.wave` on the Robot tab), never ours.
    So tabs and segments are still matched by visible English text,
    the language pin stays, and `assertVisible: "Nearby"` is still weaker than the `app.buttons["Nearby"]` it replaced.
  - **An identifier does not change a pixel**, so adding one moves no reference image.

**A Debug build also serves its screens as a tree an agent can read, and that is not a Maestro flow.**
Start the app with `--reachy-introspect <port>` and use `mise run introspect -- ls` or `-- do <action> [json]`.
Each screen with a node answers with its name, its state as JSON and its actions,
and the tree refuses an action that is not on the focused node.
It is one part of Shopify's Reflex architecture; `docs/adr/0007-introspection-tree.md` says why only that part.
The server is `#if DEBUG` and binds `127.0.0.1`, so a Release build does not contain it.
`--reachy-smoke` does not start it, because that argument stops every `onAppear` of the app.
The connect gate, the three root sheets and the tab shell have nodes; the screens inside the tabs have none.
A behavior test drives the same tree in process (`IntrospectionGateTests`), with no socket and no simulator.
`.claude/skills/drive-app` is the procedure, and `Sources/ReachyIntrospection/AGENTS.md` has the rules for a node.

Tier 2 (`test:smoke:sim`) is tagged `daemon` and excluded from `test:smoke` by tag, the way `test:sim` is gated on
`REACHY_SIM_HOST` — a plain run skips it. Its host arrives as a flow variable (`-e HOST=…`), not through the
`TEST_RUNNER_` environment forwarding the XCUITest needed. `Apps/Maestro/config.yaml` is parsed with a
`@JsonAnySetter`, so an **unknown key there is silently ignored** — the same trap `Apps/.prefire.yml` has with
comments.
`SimulatorIntegrationTests` is gated on `REACHY_SIM_HOST`, so plain `test` **skips it silently and reports green** —
run `test:sim` against a live `sim-daemon` to exercise it.
`swift test --skip-build` runs the previously built binary: rebuild with `swift build --build-tests` after editing a
test, or the run silently verifies stale code.
**Two classes of macOS crash leave no trace a normal search finds** — no `Fatal error`, no `NSException`, nothing on
stderr, and no file in `~/Library/Logs/DiagnosticReports` (which may not exist at all). Both call
`abort_with_payload`, which is not a Swift trap: a **main-actor assertion** prints
`BUG IN CLIENT OF LIBDISPATCH: Assertion failed: Block was expected to execute on queue [com.apple.main-thread]`, and
**TCC** prints `[com.apple.TCC:access] … must contain an NS…UsageDescription key`. So the search is
`log show --last 3d --predicate 'process == "ReachyMini" AND (eventMessage CONTAINS "LIBDISPATCH" OR eventMessage
CONTAINS "usage description")'` — grepping for `Assertion failure` / `NSException` / `Fatal error` returns nothing and
reads as "the app never crashed", which is how a reported sign-in crash was three times declared unreproducible.
**Only trust TCC's version when the app was launched through LaunchServices**: running the binary directly, or under
`lldb`, makes TCC read the _parent's_ Info.plist, so a correct bundle is killed anyway. For a real backtrace, sign a
copy with `com.apple.security.get-task-allow` added and run `lldb --batch -k "bt all" -k "quit" -o run -- <binary>`.
Addresses in that log are hex — `IPv4#0a184ea1` is 10.24.78.161.
Everything pipes through xcsift, which **buffers** — a run's output appears when it ends, so a wedged `xcodebuild`
and a working one look identical for as long as you are willing to wait, and the log sits at the same handful of
lines. One `xcodebuild test` sat an hour that way with no simulator test host running at all: `sample <pid>` showed
it parked on a `DTXChannel serializer queue` with nothing on the other end, and `testmanagerd` had outlived a
previous run. `xcrun simctl shutdown all` plus `pkill -x testmanagerd` clears it; running `xcodebuild` directly,
without the pipe, is what makes progress visible while it happens. It also, on long runs, truncates and reports
`status: incomplete` while hiding the real
result — verify the artifact, or rerun the tool directly
(`./bin/mise x -- swiftlint lint --strict` with the explicit path list the lint task in `mise.toml` names,
`Apps/ReachyWidget` included). Always pass those explicit paths — a bare
`.` walks into `Apps/DerivedData`, and swiftformat then "fails" on generated and vendored sources.
**`mise run lint` and `mise run format-check` work on a Linux checkout, and four separate things had to be true for
that** — each of them a way the linter was silently unavailable off a Mac, which is how a `--strict`
`function_body_length` violation reached CI with `swiftformat`, `dprint` and `Scripts/check-catalogue.py` all green.
They are wired now; the entries are here because each failure reads as something else.

- **SwiftLint needs SourceKit, and dies before reading a single rule without it**:
  `SourceKittenFramework/library_wrapper.swift:58: Fatal error: Loading libsourcekitdInProc.so failed`. So disabling
  the SourceKit-dependent rules (the `json_codec_only` custom rule and its `match_kinds`) does not help. The library
  ships in the swift.org toolchain, and `Scripts/install-sourcekit.sh` extracts it and the runtime it links —
  **324 MB out of a 3.3 GB toolchain**, straight out of the download stream, into
  `$XDG_CACHE_HOME/reachy-mini/sourcekit` (outside the worktree, so `mise run clean` cannot take it and worktrees
  share one copy). `Scripts/sourcekit-env.sh` is what the tasks source to find it; both directories go on
  `LD_LIBRARY_PATH`, because only the libraries under `swift/host/compiler` find each other by rpath. There is no
  Swift compiler afterwards and none is wanted: `swift build` / `swift test` stay out of reach because the targets
  import SwiftUI and CoreBluetooth.
- **`sh` is not bash here.** mise runs an inline task with `sh -c`, which is bash on macOS and **dash** on Linux,
  where `set -o pipefail` — two dozen occurrences in `mise.toml` — fails as `set: Illegal option -o pipefail`. The
  fix is a `#!/bin/bash` shebang inside the `run` block, the way `project` and `storybook` already have one;
  `unix_default_inline_shell_args` is _not_ available, because mise ignores that setting outside the global config
  ("ignored for security reasons") and warns about it on every invocation.
- **Four of the pinned tools are macOS binaries** (tuist, xcsift, Prefire, asc), so `mise install` fails outright and
  `set -e` used to end `bootstrap.sh` before it wired the git hooks. Its Linux branch writes those four into
  `disable_tools` in the gitignored `mise.local.toml` — a file rather than an exported variable, so a later
  `mise run lint` in a fresh shell still works. The one that then goes missing inside a task is xcsift, which the
  lint task pipes swiftlint through; it falls back to `swiftlint --quiet` instead.
- **The pre-commit hook does not go through a task.** It is `mise x -- hk run pre-commit`, so it sources
  `sourcekit-env.sh` itself — without that line every commit on a Linux checkout fails inside hk's swiftlint step.
  **swiftformat and `#expect` disagree about key paths, and the formatter wins.** `preferKeyPath` rewrites
  `allSatisfy { $0.isTappable }` into `allSatisfy(\.isTappable)`, which the macro cannot expand: the build fails with
  `call can throw, but it is not marked with 'try'` at `macro expansion #expect`, pointing at generated code rather
  than at the line you wrote. So `mise run format` breaks a test that compiled a minute earlier, and undoing it by hand
  is a loop — the next format run puts it back. Assert on a mapped array instead
  (`map(\.isTappable).contains(false) == false`), which the rule leaves alone.
  `mise run clean` only clears `.build` — `Apps/DerivedData` (Xcode's, several GB) is not touched.
  **SwiftPM holds one `.build` lock per worktree**, so a second invocation waits instead of failing, printing
  `Another instance of SwiftPM (PID: …) is already running` — a line that never appears when the output is piped
  through `tail`. A run that timed out in your tool keeps running and keeps the lock, and every later command then
  looks like the code under test is hanging. Check `pgrep -f 'swift-build|swift-test|swift-frontend'` before
  diagnosing a hang, and run one SwiftPM process at a time.
  **A hang with no test output at all is the compiler, not the code.** `ps -o command= -p <frontend-pid>` names the
  `-primary-file` it is stuck on and `sample <pid>` names the pass. One shape found here: a closure nested inside an
  `AsyncStream { continuation in … }` builder that captures the escaping continuation (e.g. `lock.withLock { … }`
  assigning it to a stored property) emits a `convert_escape_to_noescape` that sends the `ClosureLifetimeFixup` SIL
  pass into a dominator walk it does not return from — 20+ minutes of one core, no diagnostic, no timeout. It is a
  diagnostic pass, so `-Onone` does not avoid it; flatten the nesting and lock by hand instead
  (`Tests/ReachyKitTests/RemoteControlChannelTests.swift` carries the worked example).
  Two files sharing a basename in one target fail as `couldn't build <name>.swift.o because of multiple producers`,
  never as a redeclaration and never naming the other file — check `find Sources -name Foo.swift` before adding one.
  `sim-daemon` **cannot** serve `/wifi/*` or `/update/*`: `--wireless-version` crashes on import (`.venv-sim` has
  neither `nmcli` nor `cryptography`), and `main.py` would run robot-image maintenance on your Mac. Those routes are
  covered by `StubURLProtocol` / `LocalWebSocketServer` and real hardware only. BLE likewise — the robot's GATT service
  is Linux/BlueZ, so nothing simulates it.
  `.venv-sim` does hold the daemon's own source (`lib/python3.12/site-packages/reachy_mini/`) — read
  `daemon/app/routers/*.py` and `daemon/app/services/` there rather than inferring a route's shape. Still a
  specification (rule 1), never code to port.
  It is 1.3 GB and gitignored, but it is filled by `uv pip install`, which writes APFS clones instead of copying out
  of its cache: a second worktree builds one in under a second and consumes ~6 MiB of actual disk. The venv itself is
  still created by `python -m venv` — mjpython wants a real framework build, and `uv venv` was never tried against
  mujoco. **Do not move it out of the worktree to share it between them**, and do not read the old advice to wait out
  pip: an install that takes minutes now means a cold `~/.cache/uv`, not normal behaviour.
  Both a relocated copy and a clean install into `~/.cache` leave the daemon stuck before it binds :8000, logging
  `External plugin loader failed` — while the same venv under the worktree serves in four seconds. The cause is not
  the scanner binary (it executes fine from either path) and was not identified; the shared-cache experiment is a
  dead end, not an unfinished idea. Probe readiness on `/api/daemon/status` — **there is no `/api/status`**, so a
  poll for it reports a healthy daemon as down.
  **On 1.11.0 only the first start after a fresh venv is slow, and `test:sim`'s WebRTC case still times out here —
  for a different reason than it did on 1.10.0.** Measured on 2026-09-30.
  The first start logged "External plugin loader failed" once and bound :8000 about eight and a half minutes later:
  GStreamer scans its registry in-process, and `sample <pid>` shows `gst_registry_scan_plugin_file`, which is work,
  not a hang.
  The second start logged no loader warning and bound in about five seconds,
  so the registry is cached now — on 1.10.0 every start cost the same five minutes, measured twice.
  TURN works again: 1.11.0 fetches its credentials from the fastrtc proxy Space rather than the dead
  `turn.fastrtc.org`, and logs `Refreshed 6 TURN server(s)` where 1.10.0 logged `Failed to fetch TURN credentials`.
  That was the old explanation for the WebRTC case timing out at 60 s,
  and it is not the whole one: with TURN fixed the case still times out, and the other seven still pass.
  On the machine it was measured on, `reachymini_webrtc_sender` fails at `GstOsxAudioSrc` with
  `streaming stopped, reason not-negotiated (-4)`, so no producer ever registers on :8443 —
  and that Mac's default input is `Jump Desktop Microphone`, a virtual eight-channel device.
  The likely cause is that device; switching the input to confirm it was not tried.
  Check `system_profiler SPAudioDataType` for the default input before blaming the client or the daemon,
  and note that the tell `mise.toml` names beside `GST_PLUGIN_SCANNER`, `No caps found for stream audio_0`,
  is absent here too.
  **1.12.0 behaves the same, measured on 2026-10-16:**
  the first start after the venv rebuild bound :8000 about eight minutes later,
  and `test:sim` passed seven cases with the WebRTC one timing out on the same `not-negotiated (-4)`,
  with `Jump Desktop Microphone` still the default input.
  **1.14.0 on that same Mac did not get past `Daemon version: 1.14.0`, measured on 2026-11-06.**
  The process sat at 0 % CPU, and `sample <pid>` showed `gst_osx_audio_device_provider_probe` in a `mach_msg`
  to the audio server under `gst_core_audio_open_device`: a wedge, not the registry scan.
  `GST_PLUGIN_FEATURE_RANK` did not keep the provider off.
  Renaming `libgstosxaudio.dylib` to `.disabled` in that worktree's `.venv-sim` did, and the daemon bound 90 s later,
  so a daemon that only has to answer HTTP can be had that way, with no audio and no `test:sim` WebRTC case.
  **1.15.1 on that Mac, with the plugin renamed before the first start, measured on 2026-11-25:**
  the registry scan took about six minutes, and `test:sim` passed nine of ten cases.
  The WebRTC case still times out, and from 1.15.0 the daemon says why:
  `POST /api/media/acquire` answers 500 `Media pipeline failed to start` ("Failed to find a usable audio src")
  in about 25 ms, and the daemon stops its central relay (pollen-robotics/reachy_mini#1567).
  So that daemon is also the one live stand-in for a robot whose camera did not start
  (`CameraSession.Phase.mediaDidNotStart`).
  **1.16.0 on that Mac, with `gstreamer-bundle` 1.28.9, measured on 2026-12-09:**
  with the stock plugins it wedges in the same place, after the registry scan.
  With the plugin renamed it bound 13 s later, because the registry was already scanned,
  and `test:sim` passed nine of ten cases, the WebRTC one being the tenth.
  The acquire now answers 200, and `media/status` says `available: true`,
  although "Failed to find a usable audio src" is still in the log and no producer registers on :8443.
  So this daemon no longer stands in for a camera that did not start; 1.15.1 does.
  **1.13.0 sends anonymous usage events to Pollen by default**, so `sim-daemon` exports
  `REACHY_MINI_TELEMETRY=0` unless `REACHY_SIM_TELEMETRY=1`.
  The media server's `:8443` is fixed in the daemon (`media_manager.py`), so a second daemon beside a running one
  needs `--no-media`; with it and `--fastapi-port`, HTTP and telemetry answer, and the JSON-RPC relay does not,
  because it is reached over the WebRTC data channel alone — `/ws/sdk` does not route it.
  The relay's reply shapes were therefore read by driving the daemon's own `JsonRpcRelay` from the venv's Python
  with a real `AppManager` (issue #234).

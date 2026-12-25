# Preview and simulator notes

Snapshots live in `Apps/` as an Xcode target because they need an iOS simulator, so `swift test` never sees them.
`mise run project` writes the storybook playbook before calling tuist: `Apps/ReachyStorybook/Generated` is gitignored
and `Project.swift` globs it unconditionally, so generation — and with it `build:app` and every snapshot task — failed
outright on a fresh clone and in CI until the generator ran. Do not drop that step.
`Apps/<App>/Previews/**` is in the storybook and snapshot targets' `sources` but **not** in the app target's
(`ReachyMini/Sources/**` only), so a helper the app itself must see belongs in `Sources/`.
**Previews compile only in the Xcode targets, so `swift build` cannot vet them** — and Prefire copies each preview
body into a generated file, where a leading-dot call resolves against the type expected _there_. A `static func`
helper for an element type therefore belongs on that element (`KnownRobotsModel.Entry.preview`), not on its owner:
the latter compiles under SwiftPM and fails the snapshot target 17 minutes later.
A new _directory_ of previews needs four edits, not one: `sources` in `Apps/.prefire.yml` (Prefire reads its own
list, not the target's), the `sources` of **both** preview-hosting targets in `Project.swift`, `testable_imports`
for any module those previews name — the generated file imports that list and nothing else — and the explicit
directory list `prefire playbook` is handed in `mise.toml`, which appears in **two** tasks (`project` and
`storybook`). Miss the first and the previews compile while generating no tests at all, which reads as everything
passing; miss the last and the previews are simply absent from the storybook, with no error anywhere.

**The simulator the tests run on is slimmed, and `bootstrap.sh` is what does it.** `simslim` is pinned in
`mise.toml` like every other tool; `Scripts/simslim.sh` resolves the device the snapshot and smoke tasks name
(`REACHY_SNAPSHOT_SIM` / `REACHY_SNAPSHOT_OS`) and applies one of the two profiles committed in `Scripts/simslim/`.
Slimming writes `launchctl disable` entries into that simulator's own launchd database and reboots it. Measured on
iOS 27.0 / `iPhone 17 Pro`: stock is 294 processes and 2.89 GB (`phys_footprint`) against **110 and 1.12 GB** on
`dev.json`, and **71 and 583 MB** on `ci.json`.

- **`dev.json` keeps `widgets` and `siri` because of what this app is, not out of caution.** The `widgets` category
  disables `PosterBoard`, `chronod` and `liveactivitiesd`, and this repository ships a widget extension, a Live
  Activity and nine Control Centre controls — none of which updates on a simulator without those three. App Intents
  are executed by `siriactionsd` and indexed by `com.apple.linkd`, which sits in the `other` category and is
  therefore named in `keep` rather than paid for by keeping all fourteen of them. Nothing _automated_ needs any of
  it — the Live Activity previews are plain SwiftUI views the snapshot target renders in-process, and the smoke test
  launches the app and walks tabs — so `ci.json` keeps nothing at all.
- **It does not move a reference image, and that is measured rather than assumed.** The 470-test snapshot suite ran
  stock and then fully slimmed with 0 failures both times and all 1880 reference PNGs byte-identical; the smoke run
  passed slimmed at an unchanged 31.4 s. The plausible worry is timing — a preview holding an indeterminate
  `ProgressView` captures at whatever phase it reached — and it does not materialise. Compare checksums either side
  of a run to check this, not `git status`, which an uncommitted tree misreads.
- **What it buys is memory, not speed.** In that same pair the second run dropped 617 s → 199 s purely because it
  reused the first one's compile in the same DerivedData; the test phases were 119.5 s and 116.0 s.
- **Applying it is a no-op when the state already matches** — 3.3 s, against 93 s to slim a stock device cold and
  58 s to undo it (measured on a laptop; a runner is slower). That is what makes it safe to run from `bootstrap.sh`
  every time and from CI on every job, rather than something to do once and remember.
- **The state is per-simulator and resets to stock silently** — on `erase`, on delete-and-recreate, and on a device
  from a new runtime, with nothing failing and no test going red. `mise run simulator:check` is what says so:
  `verify` against the profile, then `doctor --requires widgets,siri`, then `measure`.
- **Networking is untouched**, so discovery, the daemon's HTTP/WebSocket API and WebRTC are unaffected: the disable
  list carries no `mDNSResponder`, `configd` or `networkd`, and `sharingd` is always left enabled.
- **CI slims unconditionally, and that is a bet on where CI runs rather than a free win — the numbers are in the
  comment above the smoke step.** `smoke` is the only job that boots a simulator, and `test:smoke` boots it _before_
  xcodebuild compiles, so a stock one holds its 2.89 GB through the whole build on a three-core, 7 GiB runner. That
  costs real time, and the pair that shows it is two runs of the same tree — **34147407915 with the step, 34148583326
  without**: the smoke step alone was **5.0 min slim against 10.3 stock**, and 5.0 / 6.1 / 7.2 across three slimmed
  runs against 10.1 / 10.2 / 10.3 / 10.9 / 10.9 / 12.5 across six stock ones — **4.7 min a run** on the means.
  Reaching that state from scratch costs 5.9–6.2 min — ~2.7 the first boot this job pays anyway, ~3.4 the 170
  `launchctl` transitions, all of which fail on pass 1 under iOS 27 and land on pass 2 — which is more than it gives
  back: job totals **13.0 / 14.0 / 15.5 against 12.0 / 12.1 / 12.4 / 13.0 / 13.1 / 14.8**, **1.3 min a run worse** on
  the means, and consistent enough across three slimmed runs not to be runner noise. The cost is per _machine_, not
  per job: an ephemeral runner is a new machine every time, a self-hosted one keeps the overrides and gets the
  laptop's 3.3 s no-op with the 4.7 min still won. This repository's CI is moving to a self-hosted Mac, which is what the default is for; until it moves,
  the hosted runners pay that ~1.3 min. If that ever needs shrinking, the untried variant is a leaner profile — the
  launchctl cost is per daemon, and `widgets` alone is 675 MB across three of them.
- **Both CI and a laptop slim with `dev.json`, and that is not an oversight.** A self-hosted runner is somebody's Mac,
  so a job that re-slimmed the shared device to `ci.json` would strip the widgets and App Intents they hand-test
  between one run and the next. `ci.json` is for a simulator nothing else uses, and only `REACHY_SIMSLIM_PROFILE=ci`
  selects it.

**Four device/runtime identifiers are in play, and they deliberately do not match.** Changing one without the others
either re-records everything or fails the run outright:

| Identifier                     | Set in                               | What it is                                                                                                                                                  |
| ------------------------------ | ------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `iPhone 17 Pro`                | `mise.toml`, `REACHY_SNAPSHOT_SIM`   | The simulator the tests execute on. Renders every image, runs every flow, and is the one `simslim` reconfigures — one variable across all four, on purpose. |
| `iPhone18,1`                   | `.prefire.yml`, `simulator_device`   | The same machine as a model id. Prefire aborts on a mismatch.                                                                                               |
| `iPhone 16 Pro`, `iPad Pro 11` | `.prefire.yml`, `snapshot_devices`   | `ViewImageConfig`s — frame size and traits, and the filename suffixes. Not devices anything runs on.                                                        |
| `27.3` / `27`                  | `REACHY_SNAPSHOT_OS` / `required_os` | Full runtime for the destination; major only for Prefire's check.                                                                                           |

So a reference named `…-iPhone-16-Pro.png` was rendered on an iPhone 17 Pro, at iPhone 16 Pro dimensions. A
different iOS runtime renders text differently and every reference would have to be re-recorded.
**The references are on iOS 27.3 since 2026-12-25, and the move recorded 1357 of them again.**
Xcode 27.3 (27C47) installs that runtime, and it has the iPhone line, which iOS 27.1 does not:
27.1 has `iPhone Duo` as its only device type.
The rest of the references came out byte-identical.
Two things in the system moved the 1357, and no screen of this app broke:

- a row in a grouped list is inset by 20 pt and not 16, so some captions wrap one word earlier;
- `ContentUnavailableView` draws a larger symbol and a smaller description.

**One capture is not stable there, and it is the system's search symbol.**
In `Apps — over the relay` and its `Hub unreachable` state, an iPhone draws the symbol at 41 px in one run
and at 38 px in the next, with the same build on the same simulator.
Seven runs of that class gave both sizes, and nothing else in the frame moved.
So a failure whose only difference is the box `(369, 1566)…(410, 1608)` is this and not a change of yours.

A Mac that has the runtime and no `iPhone 17 Pro` on it needs
`xcrun simctl create "iPhone 17 Pro" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro
com.apple.CoreSimulator.SimRuntime.iOS-27-3`.
**Adding a size to `snapshot_devices` costs +816 references and roughly +100 MB of LFS**, one per preview per
appearance, so weigh that before a third entry (#114 measured it and decided against).
**Its position in the list used to be load-bearing, and it no longer is — fixed twice over.**
`PrefireSnapshot.init` evaluates the preview body once and keeps the view,
and the stencil used to build one and render it for every entry and both appearances,
so all four captures shared the models that body built, and a teardown in the first reached the other three.
`Device check — robots found`, `Device check — permission denied` and `Controller — recording`
kept their seeded state only in the **first** capture,
because `DeviceCheckView` stopped its browser and `ControllerScreen` ended the take in `onDisappear` —
the `iPad Pro 11` reference for "robots found" read "No robots found".
Both teardowns now sit behind the preview switch (`browsesLiveNetwork`, `reachyPreviewMode`),
which fixes those two screens,
and the stencil now builds the `PrefireSnapshot` inside its loop, so every capture renders a preview of its own,
which fixes the class.
Each was measured without the other: either one alone re-recorded the same nine references, byte for byte,
with the first capture of each unchanged.
So a new size may go anywhere in the list — by construction, not by actually reordering it.
See "Each capture builds its own preview" in `Sources/ReachyUI/AGENTS.md`.
**`required_os` is compiled into the generated tests, not read at run time.** Editing `.prefire.yml` without
rebuilding the snapshot target leaves the old value in `…PreviewsTests.generated.swift`, where it is a `fatalError`
and not a failed assertion — `Switch to iOS 26 for these tests`. Reached through `record`, which deletes every PNG
before it runs anything, that is every reference gone and every test crashing. Rebuild after changing the pin, then
prove one class runs (`test-without-building -only-testing:…/JoystickPadPreviewsTests`) before recording.
**Every preview is captured in both appearances**, by `Apps/ReachyUISnapshotTests/PreviewTests.stencil` — a fork of
Prefire 6.1.0's built-in test template, which is why the package requirement is `.exact` rather than
`upToNextMajor`. Light keeps the name it always had and dark takes a `-dark` suffix, so adopting it added 500 files
and modified none. What a dark reference can and cannot prove — glass renders light in both — is in
`Sources/ReachyDesign/AGENTS.md`. `simctl ui … appearance light` survives in `snapshots:_run` as belt and braces
only: the injected trait decides, measured by re-recording the surfaces gallery on a dark simulator and getting
byte-identical images.
**References are English-only**, pinned by `-testLanguage en -testRegion US` on the `xcodebuild test` line. Every
user-facing string is localizable, so a simulator left in another language re-renders all 1000 of them in it.
Run `test:snapshots` before `test:snapshots:record` — it names every reference that moved, which `record` then
overwrites blind. If _every_ reference moved, suspect the environment rather than the code: check one nothing could
have affected (`JoystickPad`) against HEAD with `git show HEAD:<png> | git lfs smudge > /tmp/old.png`.
**`record` deletes all ~1100 PNGs before it runs anything, so a snapshot target that fails to _build_ leaves you with
every reference gone** — and `git checkout` brings back only the tracked ones, not the new references an earlier run
had just written. Get `mise run snapshots:_run` to compile first, then record. This is easy to walk into because
`swift build` cannot see the mistake: `Previews/` is excluded from the SwiftPM target, so a preview that does not
compile is invisible until `mise run project` plus a snapshot build. Watch for `failed to produce diagnostic for
expression` in particular — it names the enclosing function and nothing else, and one cause is unifying an optional
`@MainActor` closure with `nil` in a ternary (`PreviewScene.advancedSection` uses an `if` for exactly that reason).
**A successful `record` reports every test as failed** — 1488 failed / 0 passed is what a clean recording looks like,
because swift-snapshot-testing fails a test whenever it writes a reference. The exit code says nothing;
`git status -- '*__Snapshots__*'` says what actually moved. Check the PNGs are still _there_ first
(`find Apps -path '*__Snapshots__*' -name '*.png' | wc -l`) — that count is the one thing separating a recording from
the build failure that deletes all of them.
**Adding previews can move references belonging to screens you did not touch — but not in proportion to how many.**
Every preview holding an indeterminate `ProgressView` — anything named _loading_, _scanning_, _connecting_,
_waking up_, _building_ — captures that spinner at whatever phase it reached, and the phase depends on where in the
run the test lands, so what actually moves things is a shift in the run's timing rather than the act of adding a
preview. One session added fourteen previews and roughly twenty unrelated references moved in every run; three later
additions (eight previews, then one, then six — one of them carrying a spinner) moved none at all. So treat a wide
sweep as something to explain rather than to expect: it is not flakiness and not the environment — the same suite on a
clean HEAD passes, and re-recording settles it. Diff one to confirm nothing but the spinner moved before accepting it.
Reference images are
**Git LFS**; `bootstrap.sh` enables the filter, and without it they check out as text stubs.
**What a tree full of those stubs looks like is not "missing images", and that is the entry.** Every snapshot test
crashes at `SnapshotTesting/UIImage.swift:31` — `UIImage(data:)!`, a force-unwrap of the _reference_ file, which is
nil because the file is `version https://git-lfs.github.com/spec/v1` rather than a PNG. The run reports 0 passed
against however many started, restarts, and crashes again, so it reads as a fatal bug in whatever preview happens to
sort first. `file <any reference>` answering `ASCII text` settles it in one command; the fix is
`./bin/mise x -- git lfs checkout`, which materialises them from `.git/lfs` with no download when the objects are
already there. **`git status` itself is the tell**: run bare it fails with `git-lfs filter-process: git-lfs: command
not found` and reports zero changes, because git-lfs is pinned in `mise.toml` and not on a bare PATH — which is also
how the stubs got there. LFS uploads objects from
a `pre-push` hook, and `core.hooksPath` makes git ignore `.git/hooks` — so its four hooks are tracked in `.githooks/`
alongside the hand-written ones. Drop them and `git push` sends pointers with no data behind them — which is what
their own generated message invites you to do, and it is the wrong reading of the failure: git-lfs is pinned in
`mise.toml` rather than installed globally, so all four exit 2 with "not found on your path" on a checkout where
nothing put it on a bare PATH, and for `pre-push` that blocks every push. They try the bare call first (a Mac that
has one behaves exactly as before) and fall through to `bin/mise x --`.
**Entire chains onto these hooks, and it reinstalls itself at every agent turn.** `entire enable` renames each hook
to `<name>.pre-entire`, writes its own wrapper under the original name, and the wrapper calls the renamed file last.
Its session hooks repeat that check at every turn start, so folding the entire call into the tracked hook is undone
within one turn — worse, the tracked file becomes the new `.pre-entire` and chains to a second entire call. The
`.pre-entire` files are therefore tracked as well: git-lfs and hk live in those, the wrapper lives in the original
name, and `entire configure --force` leaves both alone. Leave a `.pre-entire` out of the commit and the next
checkout gets an entire-only `pre-push` with no git-lfs behind it — pointers with no data again. Entire takes the
remote name alone and does not read stdin (measured), so `git lfs pre-push` still gets the whole ref list.
Adding a reference image still needs an explicit `git add`: the LFS filter decides how a staged file is _stored_, and
the pre-commit hook only re-stages what it reformatted (`*.swift`, `*.md`) — neither one stages a PNG for you.
No CI job _compares_ references — local Xcode and the CI pin differ, so references recorded on one fail on the
other. What CI does run is `preview-build` (`mise run snapshots:build`): build-for-testing on a generic destination
compiles every preview, the Prefire generation and the snapshot target, so a preview that does not compile fails the
PR instead of surfacing minutes into a local run — or after `record` has already deleted every reference.
`test:snapshots` compares the images either side of the run and fails if any had to be written — Prefire generates
`record: .missing`, so a reference that does not exist yet is created rather than compared.
The compact root used to capture as a near-blank ghost, which made `Root-connected`, `Root-no-camera` and
`Root-unreachable` byte-identical on iPhone — three references verifying nothing. Splitting the root into a gate and
a five-tab shell ended that: each root capture now renders the selected tab's content. Two iPhone captures may still
collide legitimately, when the state they differ in belongs to a tab neither is showing; that is a sign the preview
is pointed at the wrong tab, not that the capture is dead.
`Apps/.prefire.yml` carries no comments on purpose: Prefire's hand-rolled YAML parser reads a comment line ending in
`:` as a config key, warns, and moves on — a helpful comment silently becomes an unknown setting.
**Macros that ship with Xcode rather than with the toolchain break `swift build`.** The pinned swift.org toolchain has
no `SwiftUIMacros`/`PreviewsMacros` plugin, so `#Preview` and `@Entry` fail with "plugin for module … not found".
Previews therefore live only in `Sources/ReachyUI/Previews`, which `Package.swift` excludes from the target, and
environment keys are written out by hand — swiftformat's `environmentEntry` rule is disabled for that reason.

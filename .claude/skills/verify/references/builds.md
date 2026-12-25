# Build and release notes

## Quick Reference

```bash
./bin/mise run build          # Debug build (piped through xcsift)
./bin/mise run build:app      # Build the ReachyMini app target (generates first)
./bin/mise run build:app:ios  # Same, for iOS — the only task that compiles the widget's controls
./bin/mise run build:app:tv   # The Apple TV app, for the tvOS simulator — no CI job builds it
./bin/mise run device         # Build, install and launch on the connected iPhone
./bin/mise run test           # All tests, parallel
./bin/mise run test:filter T  # Filter tests
./bin/mise run lint           # SwiftLint --strict + arbitre + lockstep/pin checks
./bin/mise run format         # Format all (hk fix --all)
./bin/mise run format-check   # CI formatting check
./bin/mise run project        # tuist generate (Apps/)
./bin/mise run inspect:bundle # Upload an iOS bundle-size analysis to tuist.dev
./bin/mise run share          # Upload a built app to tuist.dev Previews (share link)
./bin/mise run sim-daemon     # Simulated robot daemon (MuJoCo, LAN-reachable)
./bin/mise run test:sim       # Integration tests against a running sim-daemon
./bin/mise run test:smoke     # Maestro: build, install, walk the connect gate on a simulator
./bin/mise run test:smoke:sim # Same plus the full user path against a running sim-daemon
./bin/mise run test:flows     # Re-run the flows against the installed app, no compile (13 s)
./bin/mise run introspect -- ls  # Read or drive a running Debug build as JSON (.claude/skills/drive-app)
./bin/mise run release:ios    # Archive Release and upload to TestFlight (docs/release.md)
./bin/mise run release:macos  # Archive, notarize, staple and zip for Developer ID
./bin/mise run asc -- ...     # App Store Connect CLI with the release key loaded
./bin/mise run update-spec    # Refresh + normalize daemon OpenAPI spec
./bin/mise run geometry:usdz  # Export the robot's USDZ for object-tracking training (#77)
./bin/mise run theme:colors   # Regenerate Theme*.colorset from ReachyTheme.palette
./bin/mise run theme:icons    # Regenerate the six AppIcon*.icon bundles from the palette
./bin/mise run test:snapshots # Snapshot-test every ReachyUI preview (iOS Simulator)
./bin/mise run test:snapshots:record  # Re-record the reference images
./bin/mise run snapshots:build        # Compile previews + snapshot target, run nothing (CI's preview job)
./bin/mise run storybook      # Browsable catalogue of every preview, on a simulator
./bin/mise run simulator:slim  # Slim the iOS simulator the tests run on (bootstrap.sh does this too)
./bin/mise run simulator:check # Is it still slim, what does it cost, do widgets and App Intents still work
./bin/mise run simulator:stock # Put it back to stock
./bin/mise run stickers:build  # Regenerate the iMessage sticker catalogue from art/stickers
./bin/mise run screenshots:capture # Stage Messages on a simulator and photograph it
./bin/mise run screenshots:store   # Render the App Store artboards to exact pixel sizes
```

`build` / `test` are SwiftPM only — they never compile `Apps/ReachyMini`. Use `build:app` for that; CI runs it in a
job of its own, so app-target breakage no longer reaches `main` unnoticed.
**`build:app` now compiles `ReachyWidget`, but only the half the Mac can run.** The extension is
`destinations: [.iPhone, .iPad, .mac]` and the app embeds it unconditionally, so a macOS build produces
`ReachyMini.app/Contents/PlugIns/ReachyWidget.appex` and the two reading widgets in it. The nine Control Centre
controls stay `#if os(iOS)` — `ControlWidget` is `@available(iOS 18.0, macOS 26.0, …)` and this app deploys to
macOS 15 — and so do the three `accessory*` families, which are `@available(macOS, unavailable)`. **So the old trap
survives in a narrower form**: a macOS build still reports success over code it never compiled, and that code is now
`RobotPowerControls`, `RobotActivityControls` and `RobotSoundControls`. That is how `missing return` in
`ReachyAppsWidget.swift` reached `main` in #7. `build:app:ios` (`-destination 'generic/platform=iOS'`, unsigned) is
still the only task that compiles the controls, and CI runs both — in two jobs split by platform, `App Build (macOS)`
and `App Build (iOS + widget)`, each doing its Debug and Release configuration back to back. To tell the two apart at
the artifact level, read the debug dylib: `nm …/ReachyWidget.debug.dylib | grep WakeRobotControl` answers on iOS and
is silent on macOS.
**The standard macOS runner is three M1 cores**, measured rather than assumed: `macos-15` reports 3 cores / 7 GiB /
`Apple M1 (Virtual)`, and `macos-15-xlarge` reports 5 cores / 14 GiB / `Apple M2 Pro (Virtual)`. The xlarge label does
resolve on this account, so the only thing standing between this project and roughly twice the compile throughput is
that larger runners are billed — including on public repositories, where the standard ones are free. Three cores is
why compilation dominates every number in this file. **Every job in `ci.yml` now runs on `xcode-27`, `lint-test`
included, and
with Xcode's own Swift rather than a swift.org toolchain overlaid** (`release.yml` stays on `macos-15`; it writes a
GitHub release and compiles nothing). That was #124's blocker: an iOS/macOS-27 symbol
is _absent_ from the 26.2 SDK, so `@available` does not save it and `swift build` fails over a declaration the four
app jobs compile happily. Pairing swift.org 6.3 with the 27 SDK is not the way out and that is measured: 6.3.3
against Xcode 27 beta 6's macOS SDK puts the backing storage of a `@State private` property into the synthesised
memberwise initialiser, making that initialiser private, and `ReachyUI` then fails at 401 call sites across **ten**
types — `LogConsoleView`, `AppDetailSheet`, `ViewportView`, `RootLifecycle` and six more. (`docs/research/ios-27.md`
once blamed one slow-to-type-check expression for this; that reading predates `Scripts/swiftpm-env.sh` and is wrong
— the same measurement now reports **zero** type-check timeouts.) What is given up is a release compiler; what is
gained is the configuration the app is actually built and shipped in, since all four app jobs, both release scripts
and Xcode Cloud already use Xcode's Swift. `.swift-version` stays for `Scripts/install-sourcekit.sh`, which reads
it — but **a swift.org toolchain can no longer build this package at all**, and that is #124's real local cost
rather than a CI detail: `Sources/` names 27 symbols now (`LongRunningIntent`, `View.appEntityIdentifier`), which
are absent from the 26.5 SDK that pairing is forced onto. `Scripts/swiftpm-env.sh` therefore fires only for a
swift.org toolchain, where the swap now buys a legible error instead of the 401 above; with Xcode's own Swift it
does nothing and `swift build` sees the 27 SDK, measured at 32 s for the whole package. The
`macos-*` family cannot host Xcode 27 at all — `macos-26` tops out at 26.6 — so the old two-image split is gone, and
with it the reason 26.4.1 was pinned (`actool` failing `CompileAssetCatalogVariant` for the macOS variant of an Icon
Composer `.icon` on 26.2). `xcode-27` went generally available on 2026-10-15.
Image 20261216.0451 carries Xcode 27.0 to 27.3, with 27.1 as the default,
and the simulators of iOS 27.0, 27.1 (`iPhone Duo` alone) and 27.2, and none of iOS 27.3.
The label is standard rather than `-xlarge`, so the five slots are unchanged.
**Every job builds with `/Applications/Xcode_27.3.app`, and 27.1 is the oldest that iPhone Duo accepts.**
The linked SDK alone decides what the Duo gives the app: 27.0 boxes it beside the status bar with horizontal bars,
27.1 and later make it edge to edge with vertical bars, and no Info.plist key chooses.
The Duo APIs (hinge, reserved regions, `toolbarVerticalEdge`) are absent from the 27.0 SDK as well.
Name the minor version in the path: the image's `Xcode.app` follows whichever Xcode is the default.
Every SDK in Xcode 27.3 is 27.3.
In Xcode 27.1 only the iOS one was 27.1, so the 27.1 APIs in shared code have `#if os(iOS)`
as well as `if #available(iOS 27.1, *)`, and Xcode Cloud builds with that Xcode until its workflow is changed.
**The smoke job runs on iOS 27.2** (`REACHY_SNAPSHOT_OS` in `ci.yml`), because the image has no 27.3 simulator.
Two runtimes there have an `iPhone 18 Pro`,
so `maestro-sim.sh` reads the variable too and takes the device that `simslim.sh` slimmed.
`require_duo_sdk` in `Scripts/release-env.sh` refuses an older iOS SDK in `release-ios.sh` and in Xcode Cloud's
`ci_post_clone.sh`, because an archive from Xcode 27.0 builds green and ships the boxed app;
Xcode Cloud's Xcode version is a workflow setting in App Store Connect, outside this repository.
That image's core count has not been measured, so every timing quoted here is a `macos-15` number.
**The previews job and the smoke job compile the same packages twice, on purpose.** Both build Debug for the iOS
Simulator into the same `Debug-iphonesimulator` products directory, so one job running them in sequence really does
reuse: the smoke step measured 9.9–10.7 min as its own job against **7.4** after the preview build in the same job.
It is still the wrong trade — one job costs 2.2 + 5.2 + 7.4 against two costing max(8.2, 13.1), and the merged run
came out at 15.6 min against 13.2. Serialising five minutes of previews to save three of smoke loses. Revisit only if
the goal becomes runner minutes rather than wall clock, or if a fifth slot is worth more than two minutes.
**CI's shape is dictated by five macOS slots.** A personal GitHub account gets five concurrent macOS jobs, and
`ci.yml` spends exactly five, so splitting a job further only buys a queue — that is why the four app builds are two
jobs and not a four-way matrix. It is also why the four heavy jobs carry `if: github.event_name == 'pull_request'`:
merging used to run them a second time over the tree the PR had already proved, and two runs of five jobs against
five slots is what turned a 22-minute CI into 30 (4.7 min of queueing for the app build, 8.1 for the smoke test,
measured on run 31425771024). A push to `main` is `Lint & Test` plus `Warm the SPM cache`, which is what a squashed
commit can still get wrong plus the one thing only a main run can do. Nothing gates on `lint` any more either;
`needs: lint` cost every other job a serial 40 s.
**A cache belongs to the ref that wrote it**, and that is what `warm-cache` exists for. GitHub scopes a cache created
on `refs/pull/N/merge` to that PR alone; `refs/heads/main` is the one ref every PR can read. Making the Xcode jobs
`pull_request`-only therefore left nothing to write the `SourcePackages` cache on main, and every PR restored an
empty one — 101 s of package resolution per job, measured on run 31460604091, with the 691 MB entry sitting
uselessly on `refs/pull/47/merge`. Anything cached for the Xcode jobs needs a producer that runs on a push.
**The Release tasks compile, they do not ship, and their settings say so.** `build:app:release` passes
`ONLY_ACTIVE_ARCH=YES` because Xcode's Release default is `NO`: the macOS build was compiling arm64 _and_ x86_64 in
sequence, 8.5 minutes against Debug's 3.0, for a second target triple that catches nothing the first does not
(WebRTC's macOS slice is `macos-x86_64_arm64`, so even the link is covered). Both Release tasks also pass
`DEBUG_INFORMATION_FORMAT=dwarf` to drop the dsymutil pass. `release-ios.sh` archives with the defaults, so what
ships there still carries dSYMs — check the release scripts, not the mise tasks, before concluding something is
missing from a shipped artifact.
**What ships on macOS is arm64 alone, and that is a shipping decision rather than a build-time saving.** Apple opened
it on 2026-09-01: a Mac App Store app requiring macOS 13 or later may drop its Intel slice, and this app's floor is
macOS 15. `release-macos.sh` therefore passes `ARCHS=arm64` **on the archive command line** — a project setting would
not reach the SPM package targets Xcode builds as implicit projects, which is all of ReachyKit, ReachyUI and
ReachyMedia. The same archive is exported twice, so the notarized Developer ID build loses Intel with the App Store
one; that half is ours to decide rather than Apple's, and macOS 26 is the last release Intel sees either way. The
script asserts it with `lipo -archs` on the archived binary, because dropping the flag would put the universal slice
back with the build still green.
`REACHY_XCB_EXTRA` is the seam for settings that belong to CI and not to a laptop: every xcodebuild task in
`mise.toml` interpolates it, and `ci.yml` sets it to `COMPILER_INDEX_STORE_ENABLE=NO`. Index-while-building stays on
locally because Xcode.app reads that index out of the same `Apps/DerivedData` these tasks write to.
The four Xcode jobs share `.github/actions/xcode-workspace`: mise, an `Apps/DerivedData/SourcePackages` cache (the
package graph was being resolved from scratch in every job — 82 s, 97 s, 108 s), the OIDC session,
and **one** `tuist generate`. The build steps then run under `MISE_TASK_SKIP_DEPENDS: "true"`,
because every `mise run build:app*` otherwise re-runs its `depends = ["project"]` — that cost the old single
app-build job four generations for one workspace. The variable takes `true`/`false`, not `1`, and rejects anything
else outright.
Generation stays last in that action, because the SourcePackages restore must come before it.
`Apps/Tuist.swift` reads `TUIST_CACHE_ENABLED` _at generation_,
so anything that changes that variable must also run before `tuist generate`.
**GitHub Actions is not the only CI, and the other one is not in this repository.** An Xcode Cloud workflow named
`Hey Reachy | TestFlight (Public)` archives `main` and uploads it; its definition lives in App Store Connect and only
`Apps/ci_scripts/{ci_post_clone,ci_post_xcodebuild}.sh` is reviewable here.
It archives iOS, visionOS, tvOS and macOS (schemes `ReachyMini`, `ReachyVision`, `ReachyTV`; one bundle ID).
**macOS joined on 2026-10-26, as the Mac App Store half of a release only.**
The notarized Developer ID zip needs an App Store Connect key that never enters CI,
so `release:macos` still makes it locally, and that is now the task's default channel.
The Mac App Store build was local until then, which tied each macOS release to an Apple ID session in Xcode on one Mac;
it lapsed between releases twice.
`ARCHS[sdk=macosx*]=arm64` sits in the Release configuration of `Apps/Project.swift` for the cloud,
which takes no command line, and `ci_post_xcodebuild.sh` checks the archived binary with `lipo`.
**One counter numbers every upload, and it is Xcode Cloud's.**
App Store Connect gives every cloud upload the cloud's own build number —
the uploads read 90, 121 and 125, the run numbers —
and a Mac build must carry a number above every Mac build before it.
The last local Mac build was 268, so the next build number in App Store Connect → Xcode Cloud → Settings
was raised above it; no API sets that field.
A local `--channel appstore` upload numbered by the commit count can land above the cloud's counter
and turn the cloud's next Mac build away.
So `ci_post_clone.sh` stamps no build number any more — it stamped the commit count plus `CI_BUILD_NUMBER` for months
and every upload read the run number all the same — and it fails a Mac build numbered 268 or less in seconds,
rather than at _Prepare Build for App Store Connect_ half an hour in, which is how cloud build 24 died.
`release:ios` and `release:macos -- --channel appstore` upload only with a `REACHY_BUILD_NUMBER` named by hand
(`require_upload_number`), because a commit-count number could land above the cloud's counter and turn its next Mac
build away. Their `--no-upload` exports and the Developer ID zip keep the commit count.
Two more things had to be fixed there. `TUIST_CACHE_ENABLED`
is exported `false` **before** `mise run project`, for the reason the step order above gives — with
`COMPILATION_CACHE_*` baked in and no cache service anywhere, every compile task waits out a CAS socket deadline; the
tell is `CAS error: deadlineExceeded(… No such file or directory (errno: 2))` next to `swift compiler caching
requires explicit module build`, and an archive that takes twice as long as it should. `ci_post_xcodebuild.sh` runs
`Scripts/check-appintents-metadata.sh` against `$CI_ARCHIVE_PATH`: every other artifact path already did, and this is
the one that ships to a public TestFlight.
`test:filter` matches type names (`RobotSessionAudioTests`), not `@Suite` display names.

# Tool setup

## Environment setup

The development environment is installed **only** via:

```bash
./bootstrap.sh
```

It installs all pinned tools (swiftformat, swiftlint, hk, dprint, arbitre, git-cliff, xcsift, tuist, simslim)
through the self-contained `./bin/mise` binary, wires git hooks (`core.hooksPath .githooks`) and slims the iOS
simulator the tests run on (`REACHY_SKIP_SIMSLIM=1` opts out — see **The tests' simulator is slimmed** below).

- Do not install tools globally (`brew install swiftlint`, `npm i -g`, etc.).
- Do not call tools bare (`swift build`, `swiftlint`) — always `./bin/mise run <task>` or `./bin/mise x -- <tool>`,
  which guarantees pinned versions and PATH.
- Swift itself is managed by swiftly via `.swift-version`, not by mise.
- Tool versions are pinned in `mise.toml` + `mise.lock`.
  hk, dprint, arbitre, swiftformat, swiftlint and xcsift come from
  [mise-shared](https://github.com/alexey1312/mise-shared): `mise.toml` includes its lists, and `mise.lock` holds the
  exact versions. After editing `[tools]`, lock **that tool only**:
  `./bin/mise lock <tool>`, which is purely additive. `trash mise.lock && ./bin/mise lock` re-resolves the fuzzy
  selectors too — `python = "3.12"` stayed 3.12.13 but its python-build-standalone build moved a release forward on
  every platform, so adding one tool arrived as a 14-line unrelated diff.
  Find updates with `./bin/mise latest <tool>` — `mise outdated` reports nothing here, because an exact pin always
  matches its own request. `latest` also hides releases younger than `minimum_release_age` (a day-old `asc` 3.7.0
  read as 3.6.1, with the real answer only in `ls-remote`'s trailing warning); an exact pin installs one anyway.
- **`mise lock` guesses a platform's asset by name, and for a tool that ships one it guesses wrong.** simslim
  publishes a macos-arm64 tarball beside its Homebrew bottles, and a plain `./bin/mise lock` wrote the
  `arm64_sonoma.bottle` — a Mach-O binary — into `platforms.linux-arm64`. Lock a single-platform tool with
  `./bin/mise lock -p macos-arm64 <tool>` so the entry names only the platform it exists on, and disable it elsewhere
  in `bootstrap.sh` (which is also what keeps `mise install` from failing the whole run on an Intel Mac).
- A `github:` tool uses **`bin=`** for a bare binary asset.
  Use `rename_exe=` for an executable inside an archive.
  mise 2026.10.20 rejects the old `exe=` option.
  Prefire uses `rename_exe=prefire`; `asc` uses `bin=asc`.
- The `hk` version in `mise.lock` must match the `hk@X.Y.Z` package URI in `hk.pkl`, and the `prefire` pin in
  `[tools]` must match the `.exact` requirement in `Apps/Project.swift` — the forked `PreviewTests.stencil` is only
  valid against that one version. Bump each pair together; `mise run lint` enforces both lockstep pairs.
- `mise run project` (tuist generate) needs a one-time `./bin/mise x -- tuist auth login` — the project is connected
  to tuist.dev (`alexey1312/reachy-mini-swift` in `Apps/Tuist.swift`). That handle names the **tuist.dev project**,
  which happens to match this repository's name only because the pre-rename project was deleted and recreated;
  renaming the GitHub repo does not rename the server-side project, so check `tuist project list` before assuming
  the two stay in step. Deleting the old project took its build and bundle history with it.
- Run every `tuist` command from `Apps/` — `Tuist.swift` lives there and tuist only searches _upward_, so from the repo
  root it finds no manifest and reports the project as unconnected to the server (`run 'tuist init'`).
- Use `mise run inspect:bundle [path]` rather than `tuist inspect bundle`: it handles the cwd, defaults to the iOS
  device bundle, and rejects a macOS one (which keeps `Info.plist` under `Contents/`, where the command wants it at
  the root). Size numbers only mean something off a Release archive — a Debug bundle carries `__preview.dylib`,
  `*.debug.dylib` and the provisioning profile, none of which ship.
- `mise run share [path]` uploads a built app to tuist.dev Previews and prints the share link. The default path is
  the `mise run device` product because that one is signed with the personal team — a preview of the unsigned CI
  build would not install on a device. The server refuses an identical re-upload (`duplicate_app_build`): rebuild or
  bump the build number before sharing again.
- **The Xcode compilation cache is on by default** — `enableCaching` in `Apps/Tuist.swift` reads `TUIST_CACHE_ENABLED`
  (default true) and bakes `COMPILATION_CACHE_*` settings into the generated project, pointing at the Unix socket of a
  per-user LaunchAgent that `tuist setup cache` creates once (bootstrap.sh runs it best-effort; it needs a tuist.dev
  session). A missing daemon is **not** the cliff it used to be: the plugin fails fast on an absent socket and the
  local CAS inside DerivedData keeps serving hits — an incremental rebuild measured 23 s with the daemon and 22 s
  without.
  CI sets `TUIST_CACHE_ENABLED=false` for every job, and no job starts a cache service.
  The two app-build jobs had a `tuist setup cache` step until 2026-10-15.
  That step waited for a socket named after the project handle, which tuist 4.209.0 no longer creates,
  so from 2026-09-29 it only logged "Tuist cache service did not start", and it was removed.
  **On CI it has been measured and it does not pay** — do not switch it on without new evidence.
  Two things were wrong with the obvious theory, and both were corrected
  before measuring: the generated project carries `COMPILATION_CACHE_*` but no `SWIFT_ENABLE_EXPLICIT_MODULES`,
  without which the Swift compiler caches nothing and says so at every build ("swift compiler caching requires
  explicit module build"); and that setting cannot come from `Apps/Project.swift`, because a project's build settings
  do not reach the SPM package targets Xcode builds as implicit projects — which is all of ReachyKit, ReachyUI and
  ReachyMedia. Passing it through `REACHY_XCB_EXTRA` does reach them. With both fixed and the cache service up in all
  four Xcode jobs, a populate-then-read pair on one commit (run 31462908387, attempts 1 and 2) came out at **13.1 min
  against 13.2 without any of it** — one job faster, two slower. Reverted. A runner's DerivedData is empty every time,
  so only the remote CAS can help, and it does not help enough to see.
  **Cache keys embed absolute paths**, so hits only come from
  a stable DerivedData path: a clean rebuild in the same DD replays from cache (119 s → 39 s measured), while the same
  build in a different DD misses every key and re-uploads everything. `Apps/DerivedData` and CI's fixed workspace path
  both qualify; a first build with an empty cache pays a population surcharge.
  Since tuist 4.209.0 the service is one LaunchAgent for the whole machine, `tuist.cas-proxy`,
  and its socket is `~/.local/state/tuist/cas-proxy.sock`.
  `tuist setup cache` removes the old per-project agent, `tuist.cache.alexey1312_reachy-mini-swift`.
  Do not wait for a socket named after the project handle: the CI step did that and never found one.
  Check the agent with `launchctl list | grep tuist`.
  **On Xcode 27.1 and 27.3 the cache can crash the build system while it replays a cached warning.**
  The error is only "The Xcode build system has crashed. Build again to continue.", and building again repeats it.
  The tell is a `SWBBuildService-*.ips` in `~/Library/Logs/DiagnosticReports` whose stack ends in
  `replayCachedDiagnostics` → `FileSpecificDiagnosticConsumer` → `__throw_bad_optional_access`.
  Measured on 2026-10-26: the snapshot scheme failed this way for one concrete simulator
  while its generic build passed, and three new Swift 6 Sendable warnings were what it replayed.
  One build with `COMPILATION_CACHE_ENABLE_CACHING=NO` gets through; removing the warnings made the cache work again.
- **Build insights reach tuist.dev through a scheme post-action, not through a command.** `tuist generate` writes
  `tuist inspect build` into every generated scheme's build action (and `tuist inspect test` into
  `ReachyUISnapshotTests`' test action), pointing at the mise-installed binary by absolute path. That post-action
  reads the `.xcactivitylog` in `Apps/DerivedData/Logs/Build`, and **`xcodebuild` writes one only when a result
  bundle is requested** — Xcode.app writes one unconditionally. So every recorded build run came from the GUI, while
  `mise run build:app` ran the post-action, got "couldn't find the most recent activity log", and left the build
  green: a post-action's exit code is not the build's. Hence `-resultBundlePath` on the xcodebuild tasks; drop it and
  the insights silently stop. `tuist xcodebuild build` is the alternative the docs name, but it would have to wrap
  the xcsift pipe.
- **On CI the post-action also needs a session, and it comes from OIDC, not a secret.**
  `permissions: id-token: write` plus a `tuist auth login` step, which the pinned CLI answers with "Detected CI
  environment, authenticating with OIDC…". A fork's workflow gets no id-token, so the step is skipped there by
  design. What OIDC does require is the GitHub **repository connected to the server project** — and installing the
  Tuist GitHub app on the account is only half of that: the connection is a second, per-project step, and without it
  the server refuses the exchange with "No projects linked to the repository". The readable indicator is
  `repository_url`, which `tuist project show` prints only into the session log, not to the terminal; while it is
  `null`, OIDC has nothing to authorize against and PR comments cannot arrive either. The step warns rather than
  fails on that, deliberately: `app-build-ios` is what compiles the widget, and telemetry must not be what reddens it. Fallback if the connection is not wanted: an account token with the `ci`
  scope group (`tuist account tokens create alexey1312 --scopes ci --name github-ci`) in a `TUIST_TOKEN` secret —
  `tuist project tokens` is deprecated, and a user session is interactive.
  `Apps/Tuist.swift` sets `optionalAuthentication: true` so a fork can still generate, which is exactly what makes a
  missing session invisible: nothing fails, the data just never arrives. Check for `is_ci: true` after changing
  anything here — the CLI's own `build list` decoder is broken in 4.203.1 and errors on a 200 response, so read the
  JSON out of `~/.local/state/tuist/sessions/*/logs.txt`.
- **`Package.swift` declares Prefire and swift-snapshot-testing, and no target there uses them.** Only
  `Apps/Project.swift` links them. Without the declaration `swift build` and Dependabot resolved the root package
  alone and dropped five pins from `Package.resolved` (Prefire, swift-snapshot-testing, swift-syntax,
  swift-custom-dump, xctest-dynamic-overlay) that `xcodebuild` then wrote back. Every Dependabot PR failed the pin
  check that way. The cost is one `dependency 'swift-snapshot-testing' is not used by any target` warning. Keep the
  requirements in the two manifests equal; `mise run lint` checks Prefire's, and `.github/dependabot.yml` ignores
  Prefire because it cannot edit `mise.toml` and `Project.swift` in the same PR.

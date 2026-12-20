---
name: verify
description: Select Reachy Mini checks for a change. Use this skill before a PR or when a build fails.
---

# Verify a Reachy Mini change

Start with the commands in [the root guide](../../../AGENTS.md).
Select the additional checks that cover your change.
Run the commands from the repository root.

- For a package test, use `./bin/mise run test:filter <type>`.
  A filter takes the Swift type name.
- For the macOS app, run `./bin/mise run build:app`.
  For iOS, run `./bin/mise run build:app:ios`.
  A macOS build can miss iOS widget code.
- For shared visionOS code, generate the workspace with
  `./bin/mise run project`.
  Run the command below.
  CI does not compile this scheme.

```sh
./bin/mise x -- xcodebuild -workspace Apps/ReachyMiniApps.xcworkspace -scheme ReachyVision -destination 'generic/platform=visionOS Simulator' build
```

- For previews, run `./bin/mise run snapshots:build`.
  To compare images locally, run `./bin/mise run test:snapshots`.
  See [snapshot testing](../snapshot-testing/SKILL.md) for runtime selection.
- For an interaction, use [drive-app](../drive-app/SKILL.md) to check the transition.
  Use `./bin/mise run test:smoke` for the simulator flows.
  Record the device and runtime.
- For icons, use [app-icons](../app-icons/SKILL.md).
  For stickers, see [the pack instructions](../../../Apps/ReachyStickers/AGENTS.md).

## Reference notes

Use the current manifests and workflows for versions.
The notes below include historical measurements and failure reports.

- [Tool installation and caches](references/tools.md)
- [Build commands, CI and signing](references/builds.md)
- [Maestro, crashes, SwiftPM and the simulator daemon](references/diagnostics.md)
- [Devices, icons and models](references/assets.md)
- [Previews, simulator services and Git LFS](references/previews.md)
- [Module boundaries, review examples and Pages](references/review.md)

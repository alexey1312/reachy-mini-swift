# Devices and assets

**Device builds are one command: `mise run device`** (`Scripts/device-run.sh`, also the Conductor run button in
`.conductor/settings.toml`). It finds the phone itself — `devicectl list devices --json-output` carries both
identifiers per device, and they are not interchangeable: `hardwareProperties.udid` is what
`xcodebuild -destination 'id=…'` takes, `identifier` is the CoreDevice UUID `devicectl` takes, and swapping them
fails with "Timed out waiting for all destinations". The one thing it cannot discover is the signing team, which
lives in `~/.config/reachy-mini/device.env` — outside every worktree, so nothing is copied when a workspace is
created, and an exported `REACHY_DEVELOPMENT_TEAM` overrides it. Flags: `--build-only`, `--no-launch`,
`--device <udid>`; pass them after `--` (`mise run device -- --build-only`).
`devicectl` prints `Failed to load provisioning paramter list … No provider was found.` on every invocation and
succeeds anyway — check for `App installed:`, not for a clean stderr. A **locked** phone accepts the install and
refuses the launch; the script says so and exits 3 rather than reprinting the CoreDevice error wall.

**App icons are six Icon Composer bundles, generated — `./bin/mise run theme:icons`.** They live at
`Apps/ReachyMini/Resources/AppIcon*.icon` and are ordinary opaque resources: Tuist references each as one file, so
the existing `resources: ["ReachyMini/Resources/**"]` glob needed no change and nothing decomposes them into
`icon.json` plus `Assets/`. A second run must leave the tree clean — `JSONSerialization` is called with `.sortedKeys`
precisely so it does. There is **no asset catalogue for the app icon**: a `.icon` shadows a same-named `.appiconset`
completely (measured — the catalogue contributed zero renditions), so re-adding one is a silent no-op, and iOS 18–25
is served by the back-deployment rasters `actool` derives. Alternate icons are declared twice — in
`ReachyTheme.alternateIconName` and in `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES[sdk=iphone*]` — and only
`ThemeIconNameTests` keeps them in step; a mismatch fails inside `setAlternateIconName` on a device and nowhere
earlier. **No reference image covers any of this** — the suite renders views, never a Home Screen, so an icon change
is a device check plus one iOS 18 simulator install. Each extra icon is ~624 KiB in `Assets.car`.
**visionOS takes no `.icon`, so the same script writes its icon as a layered image stack.**
`Apps/ReachyVision/Resources/Assets.xcassets/AppIcon.solidimagestack` holds three 1024 px layers,
which visionOS masks to a circle and moves apart as the reader looks at it:
the default theme's gradient at the back (opaque, as visionOS requires),
the antennas and the shell in the middle, the goggles in front, drawn 14 % smaller so the antenna tips stay inside the circle.
It is a gradient-plus-glyph composer, which the README render must not be, and that is the only way to make one:
the stops come from the same `iconThemes[0]` the `.icon` bundles use, so the colours cannot drift,
but the light, the glass and the shadow are visionOS's own and not Icon Composer's.
The default theme only, because visionOS offers no alternate icons.
**`docs/media/icon.png` is a copy of the shipping render, not a second rendering of it** — the README shows the
default theme's icon, and it is refreshed by hand from a macOS build:
`iconutil -c iconset <app>/Contents/Resources/AppIcon.icns -o <dir>` and then its `icon_128x128@2x.png` (256 px,
which is the size the README already used). Do **not** re-add a gradient-plus-glyph composer to the script to
generate it: that would be a second answer to "what does the icon look like" that can drift from `actool`'s,
which is exactly the divergence deleting the asset catalogue removed. It shipped stale once already — the README
carried the coral icon for the whole of the theming work.

**The robot's USDZ is generated, and three of its steps read as something else —
`./bin/mise run geometry:usdz`** (`Scripts/export-robot-usdz.sh`, wrapping the
`ReachyGeometryExport` executable target). It writes the training _input_ for Create ML's
object-tracking template, out of the description and meshes `ReachySimulator` already carries; what
ships is the `.referenceobject` that training produces, and the USDZ itself is under `.build` and
regenerable. The target exists rather than a `Scripts/*.swift` because a script cannot link a target,
so `URDFParser` and `STLDecoder` would have to be copied — and a robot exported by a second decoder
is one that can drift from the robot on screen. `URDFFlatteningTests` is what holds the export and
`RobotSceneGraph` to the same placement for all 153 visuals, and it goes red under a transposed
composition, checked by mutating it.

- **Model I/O cannot write a `usdz`.** `MDLAsset.canExportFileExtension` answers **false** for
  `"usdz"` and true for `usdc`, `usda` and `obj` (measured on Xcode 27.0 Beta 6). So the exporter
  writes `.usdc` and the script packages it with `/usr/bin/usdzip --arkitAsset`, which is Apple's
  own packager and the mode that flattens composition arcs and adjusts the data to RealityKit's
  requirements. `usdcat` and `usdzip` are macOS's own (`Apple USD Tools`), used the way
  `release-macos.sh` uses `lipo` — nothing pins them because nothing installs them.
- **Model I/O writes no `metersPerUnit`, and USD's default when it is unauthored is 0.01.** A 0.249 m
  robot would therefore be read as 0.249 **cm** by everything downstream, with every tool reporting
  success. The script round-trips the layer through `.usda` to author `metersPerUnit = 1`, refuses to
  author a second one, and then checks the _package_ rather than the layer — `--arkitAsset` rewrites,
  so surviving the export is not the same claim as surviving that.
- **That check is `grep <(usdcat …)`, not `usdcat … | grep`, and the difference is not style.**
  `grep -q` exits on its first match, `usdcat` takes SIGPIPE writing the remaining ~160 MB, and
  `set -o pipefail` reports the pipeline as failed — which reads exactly like the metadatum having
  been lost. That misreading happened once already.
- **The antennas are left out by default, and the flag is `--with-antennas`.** `left_antenna` and
  `right_antenna` are two of the robot's nine actuators, and at the URDF's zero configuration they
  stand straight up: the export measures **0.155 × 0.391 × 0.156 m** with them and
  **0.155 × 0.249 × 0.156 m** without, base on the ground plane either way — so they are 14 cm of a
  39 cm model, and they are 14 cm that is somewhere else on a real robot. Which one trains better is a
  device question and deliberately not decided here.

**An App Group is not a wildcard capability.** `iOS Team Provisioning Profile: *` cannot carry one, so every target
that declares it — the app and each extension separately, each with its own App ID — needs it added once through
Xcode's Signing & Capabilities. `xcodebuild -allowProvisioningUpdates` reports `No Accounts` and cannot create it.
`Project.swift` already declares the entitlement and Tuist writes the `.entitlements`; what the Xcode step registers
lives in the Apple developer account, not in this repository, so it survives regeneration and cannot be scripted here.

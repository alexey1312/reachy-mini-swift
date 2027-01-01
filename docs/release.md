# Releasing Hey Reachy

Signed artifacts are produced locally; CI only publishes the GitHub release with
generated notes. Credentials never enter the repository or CI.

**The portable half of this lives in a skill.** `.claude/skills/app-store-release`
carries what App Store Connect does to every app rather than to this one: a review
that stalls for weeks and how to act on it, the recovery path once a submission has
to be cancelled, and the errors whose text names the wrong cause. It is written
without this project's ids, tasks and paths, so it also works in another repository.
Reach for it when a submission misbehaves. Everything below is what applies only
here.

## One-time setup

1. **App Store Connect API key** — App Store Connect → Users and Access →
   Integrations → App Store Connect API → Team Keys, role **App Manager**.
   Download the `.p8` once and write the credentials file:

   ```bash
   mkdir -p ~/.config/reachy-mini
   cat > ~/.config/reachy-mini/release.env <<'CONF'
   REACHY_DEVELOPMENT_TEAM=XXXXXXXXXX
   REACHY_ASC_KEY_ID=XXXXXXXXXX
   REACHY_ASC_ISSUER_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
   REACHY_ASC_KEY_PATH=/Users/you/.config/reachy-mini/AuthKey_XXXXXXXXXX.p8
   CONF
   ```

2. **App IDs and the App Group** — the first signed build with
   `-allowProvisioningUpdates` registers the bundle ids
   (`com.alexey1312.ReachyMini`, `.Widget`), but the
   `group.com.alexey1312.ReachyMini` capability must be added by hand in
   Xcode's Signing & Capabilities, once per App ID (app and widget separately,
   iOS and macOS separately). `xcodebuild` cannot create it. The iCloud
   key-value storage capability (iCloud → Key-value storage) is the same kind of
   step: add it by hand for the app's App IDs only (iOS and macOS separately,
   never the widget). Without it `NSUbiquitousKeyValueStore` quietly does
   nothing, so robots and the theme stop following the user between devices and
   no error says why.

3. **App Store Connect app record** — My Apps → New App:
   - Name: **Hey Reachy: Robot Remote** in every language, from the first version after 0.8.4.
     Until then the store says **Hey Reachy**, and the app on the device keeps that name.
   - Subtitle: whatever `metadata/app-info/<locale>.json` carries — in English
     **Unofficial app for Reachy Mini**, which says so where search shows it.
     Each translation says it too.
   - Bundle id `com.alexey1312.ReachyMini`.
   - The description must state it is an unofficial client for Reachy Mini by
     Pollen Robotics. A public TestFlight link goes through Beta App Review, so
     the name is checked before any App Store submission.
   - App Privacy: **User Content → Other User Content**, from the release that
     ships personality generation.
     That feature sends the reader's idea and the generated look words to
     Pollen's sticker Space, whose AI providers handle them,
     and the Space keeps every image and its prompt in a public dataset.
     Purpose: App Functionality. Not linked to the user. Not used for tracking.
     From 0.9.0, which ships web apps, two more answers:
     **Contact Info → Name** and **Identifiers → User ID**.
     A web app is a third party's page, and it receives the reader's Hugging Face user name and profile.
     Apple counts data that goes out through a web view, unless the web view is for the open web.
     Purpose: App Functionality. Linked to the user. Not used for tracking.
     Nothing else is collected: the app talks to the robot on the local network
     and to Hugging Face with the user's own OAuth session, and nothing is sent
     to the developer.
     Before that release the answer stays "no data collected".
   - Encryption: answered in the Info.plist (`ITSAppUsesNonExemptEncryption`),
     ASC asks nothing per build.

4. **Developer ID Application certificate** (macOS) — Xcode → Settings →
   Accounts → Manage Certificates → “+” → Developer ID Application.

5. **macOS ships through both channels**, so the Mac App Store one needs its own
   signing assets besides the Developer ID certificate: Apple Distribution and
   Mac Installer Distribution. `-allowProvisioningUpdates` creates them through
   the Xcode account the same way it does for iOS. The app record already
   carries a macOS platform beside the iOS one — `mise run asc -- versions list
   --app 6799644194` shows both — so nothing has to be created in App Store
   Connect. What is not automatic is the App Group: step 2 registers it per App
   ID, and the macOS App ID is a separate one from the iOS App ID.

## Each release

1. Bump `MARKETING_VERSION` in `Apps/Project.swift` (bare semver, e.g. `0.2.0`)
   and land it on `main` together with `version` in `docs/_data/site.json`:
   CI compares the two (`.claude/skills/hey-reachy-site`). Build numbers are the commit count — nothing to bump,
   but release from a full clone (see “The build number”).
2. Tag and push; the tag triggers the GitHub release with git-cliff notes:

   ```bash
   git tag 0.2.0 && git push origin 0.2.0
   ```

3. Produce and ship the artifacts.
   Xcode Cloud archives iOS, visionOS, tvOS and the Mac App Store build on every
   push to `main` (see “Xcode Cloud” below).
   What stays local is the notarized Developer ID zip:

   ```bash
   mise run release:macos   # archive → the notarized zip (see below)
   gh release upload 0.2.0 Apps/DerivedData/Export/macOS/HeyReachy-0.2.0.zip
   ```

   `release:ios` and `release:macos -- --channel appstore` still upload from this
   Mac, for when the cloud cannot, with a `REACHY_BUILD_NUMBER` named by hand.

`release:macos` archives once and exports that archive twice, because
`-exportArchive` re-signs per method — the two artifacts are the same build:

| Channel        | Method            | Artifact                           | Ends up in              |
| -------------- | ----------------- | ---------------------------------- | ----------------------- |
| `developer-id` | notarize → staple | `Export/macOS/HeyReachy-<ver>.zip` | GitHub release, by hand |
| `appstore`     | upload            | `.pkg` (not kept)                  | TestFlight for macOS    |

Developer ID runs first on purpose: it is the artifact that always ships, and a
failed App Store upload should not also cost you the zip. Pick one channel with
`--channel appstore` or `--channel developer-id`.

Both archive commands compile with the Xcode compilation cache off
(`COMPILATION_CACHE_ENABLE_CACHING=NO`) and then run
`Scripts/check-appintents-metadata.sh` against the archive before anything is
exported or uploaded. The intents live in a static SPM library, so the
Shortcuts app only ever sees what `appintentsmetadataprocessor` extracted into
`Metadata.appintents` — and extraction failing is a warning, never a build
error. TestFlight 0.1.1 shipped exactly that way: green archive, no actions in
the Shortcuts app. The check names every missing action instead; if it fails,
the fix is in the build, not in App Store Connect.

Dry runs: `mise run release:ios -- --no-upload` exports an `.ipa` without
uploading; `mise run release:macos -- --no-notarize` stops the Developer ID
channel after the signed export, and `--no-upload` makes the App Store channel
leave a `.pkg` in `Export/macOS/AppStore` instead of uploading it. Each flag
belongs to one channel and is ignored by the other.

### The build number

What App Store Connect receives is numbered by Xcode Cloud (see “Xcode Cloud”
below). On this Mac, `CFBundleVersion` is the commit count, computed by
`build_number()` in `Scripts/release-env.sh` and passed to both archives as
`CURRENT_PROJECT_VERSION` — for the Developer ID zip and the `--no-upload` exports;
an upload from here takes `REACHY_BUILD_NUMBER` instead. Nothing about either is
stored in the repository, which is why a release bumps `MARKETING_VERSION` and
nothing else.

**It reads the clone, not the project, and that is its one failure mode.**
`git rev-list --count HEAD` counts _reachable_ commits, so a shallow clone answers
with its own depth: an archive built from a `--depth 11` checkout carried
`CFBundleVersion 11` against the 143 App Store Connect already had, and the upload
died on ITMS-90061 after the whole thing had been compiled, signed and sent. The
archive itself is not wrong — the number is only wrong against a number that lives
on the server, so neither the build nor the export can see it.

So `build_number()` deepens a shallow clone before counting (`git fetch
--unshallow`), and refuses to hand back a count at or below `BUILD_NUMBER_FLOOR`,
the highest build App Store Connect has accepted. Both refusals happen before
`xcodebuild` starts. `mise run asc -- builds list --app 6799644194` is what says
what has actually been uploaded; raise the floor only if a build ever lands with a
number the commit count does not reach.

`REACHY_BUILD_NUMBER=<n>` overrides the whole computation, for the recovery case
where neither the history nor the floor is what you want.

**Xcode Cloud's iOS numbers run ahead of this one, and that is the one thing to
check before an iOS release.** It archives every push to `main` at the commit
count _plus_ `CI_BUILD_NUMBER`, so App Store Connect's highest iOS build is
normally higher than the commit count `release:ios` would compute — and the
archive is compiled, signed and sent before ITMS-90061 says so. Read the number
first and pass it, or raise `BUILD_NUMBER_FLOOR` to it:

```bash
mise run asc -- builds list --app 6799644194
REACHY_BUILD_NUMBER=<last + 1> mise run release:ios
```

Most iOS releases do not need `release:ios` at all — the tagged commit is on
`main`, so Xcode Cloud has already built and uploaded it, and what is left is
submitting that build. `release:ios` stays the path for anything the cloud did
not build.

### When `-exportArchive` fails

Two failures land on the same step and have nothing to do with each other.

`productbuild failed` with `CSSMERR_CSP_USER_CANCELED` in the distribution log is
the keychain: the Mac Installer identity lives in `reachy-signing.keychain-db`,
and macOS put up an access dialog that a non-interactive run cannot answer — it
"cancels" itself after a few minutes. Authorize the key once and the keychain
keeps it:

```bash
KC=~/Library/Keychains/reachy-signing.keychain-db
PW="$(cat ~/.config/reachy-mini/signing/keychain.pw)"
security unlock-keychain -p "$PW" "$KC"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$KC"
```

`release-macos.sh` does the unlock itself, right before the App Store export.
The keychain locks itself again while the archive builds,
and without that step productbuild stops the export with a password dialog
(seen on 2026-10-18 at the 0.7.2 build).
The partition list is still a one-time step.

`Failed to Use Accounts` is the Xcode account instead, and only the upload leg
needs one. Export locally and hand the artifact to the API key, which does the
upload, the group and the Beta App Review submission in one call:

```bash
mise run asc -- publish testflight --app 6799644194 --platform IOS \
  --ipa "Apps/DerivedData/Export/iOS/Hey Reachy.ipa" \
  --group c48f6abb-c178-40a2-8747-b6513add766e \
  --wait --test-notes "…" --locale en-US --submit --confirm
```

A macOS `.pkg` goes through the **same `--ipa` flag** — there is no `--pkg`, and
naming one stops the command on its own usage text. What the `.pkg` does need is
`--version` and `--build-number` (the commit count) spelled out, because it is not
a zip and `asc` cannot read either out of it:

```bash
mise run asc -- publish testflight --app 6799644194 --platform MAC_OS \
  --ipa "Apps/DerivedData/Export/macOS/AppStore/Hey Reachy.pkg" \
  --version 0.4.2 --build-number "$(git rev-list --count HEAD)" \
  --group c48f6abb-c178-40a2-8747-b6513add766e \
  --wait --test-notes "…" --locale en-US --submit --confirm
```

### When the notary answers `Invalid`

`xcrun notarytool log <submission-id>` is the only place the reason lives — the
task itself stops at "The staple and validate action failed! Error 65", which is
the symptom of a missing ticket and says nothing about why there is none.

0.4.0 failed there on `The executable does not have the hardened runtime
enabled`, once per architecture, over
`ReachyMini.app/Contents/PlugIns/ReachyWidget.appex/Contents/MacOS/ReachyWidget`.
The app target has carried `ENABLE_HARDENED_RUNTIME[sdk=macosx*]` since the first
Developer ID build; the widget was iOS-only until it gained a `.mac` destination,
so the Mac build embedded an extension nothing had asked to sign that way. **The
notary reads every executable in the bundle**, so each new embedded target needs
the setting of its own — nothing local catches it, because the export succeeds and
`codesign --verify` passes.

### `asc validate` cannot answer while another platform sits in review

A version in review holds the second, editable app info, so the app carries two —
and `validate` has no `--app-info` flag to disambiguate them. It stops on
`failed to fetch age rating declaration: multiple app infos found` before it
checks anything else. `metadata push` takes the flag and is unaffected. What
`validate` would have read is checkable by hand: `asc apps info list` for the age
rating, `asc screenshots list --version-localization <id>` for the images App
Store Connect carried into the new version.

## The store listing

The App Store copy lives in this repository, at `metadata/` — `app-info/<locale>.json`
for the fields that belong to the app (name, subtitle, privacy policy URL) and
`version/<ver>/<locale>.json` for the ones that belong to a version (description,
keywords, promotional text, support and marketing URLs). Edit those, then:

There is one directory, named after the version being pushed, and the previous one
is renamed rather than kept — two directories would be two answers to what the
store says.

**The page has six languages: `en-US`, `de-DE`, `fr-FR`, `es-ES`, `ru` and `zh-Hans`.**
`metadata/visionos/` still has five, because that text is from 0.8.0.
Each directory of `metadata/` has one file per language, and a push sends all of them.

- A new `whatsNew` needs its translation in the five other files, or they keep the notes of the version before.
- Do not repeat a word of the name or the subtitle in `keywords`: Apple already searches both.
  Choose the keywords for each language, and do not translate the English list.
- The limits are 30 characters for the name and the subtitle, 100 for the keywords,
  170 for the promotional text and 4000 for the description.
  `metadata validate` checks them.
- A language with no screenshots of its own shows the English ones.
- The name and the subtitle belong to the app and not to a version.
  App Store Connect takes a new name only with a new version, so push `app-info/` with that version.

```bash
mise run asc -- metadata validate --dir ./metadata
mise run asc -- metadata push --app 6799644194 --version 0.3.0 --platform IOS --dir ./metadata \
  --app-info 3d4b1b94-cc75-4f09-976c-951c7f7e1577 --dry-run
mise run asc -- metadata push --app 6799644194 --version 0.3.0 --platform IOS --dir ./metadata \
  --app-info 3d4b1b94-cc75-4f09-976c-951c7f7e1577
```

Push once per platform — `IOS` and `MAC_OS` carry separate version localizations
off the same files. A version sitting in `WAITING_FOR_REVIEW` still takes the URL
fields (measured on 0.2.1), so a listing does not have to be pulled out of review
to repoint it.

**`--app-info` is not optional any more.** An app that has shipped carries two app
infos — the live one and the editable one — and the push refuses to guess between
them (`multiple app infos found`). Take the editable one, which is whichever is
_not_ `READY_FOR_DISTRIBUTION`; `asc apps info list --app 6799644194` names both
with their states, and the id changes when a version ships, so read it rather than
copy the one above.

**`whatsNew` is per platform, and the file cannot say so.** Apple refuses the field
on an app's **first** App Store version (`Attribute 'whatsNew' cannot be edited at
this time`) — and "first" is counted per platform. On 0.3.0 macOS took it, because
0.2.3 had shipped, while iOS refused it, because iOS had never been approved. The
whole localization fails on that one field, taking the description with it. So
`metadata/` carries `whatsNew` for the platform that can take it, and the other one
is pushed from a copy with the field dropped:

```bash
mkdir -p /tmp/metadata-ios/version/0.3.0 /tmp/metadata-ios/app-info
cp metadata/app-info/*.json /tmp/metadata-ios/app-info/
for f in metadata/version/0.3.0/*.json; do
  python3 -c "import json,sys; d=json.load(open(sys.argv[1])); d.pop('whatsNew'); \
    json.dump(d, open('/tmp/' + sys.argv[1].replace('metadata', 'metadata-ios', 1),'w'), indent=2, ensure_ascii=False)" "$f"
done
```

`asc validate` then reports `what's new is empty` as a warning on that platform,
which is the expected reading and not a blocker.

Everything that is not a localization is set once and stays: category, content
rights, age rating, availability, price, and the reviewer contact and notes. They
are listed by `asc validate --app 6799644194 --version-id <id> --platform <p>`,
which is the one command worth running before every submission — it prints an
ordered remediation plan and exits non-zero while anything is missing. Screenshots
and the reviewer notes are carried into a new version by App Store Connect itself,
so `versions create` starts with both already in place — check them rather than
re-upload them.

**`asc review submit` fails after doing the work, and the failure is a false
negative.** It creates the review submission, adds the version to it, and then
cannot read its own item back: the items endpoint answers without relationships
unless asked for them, so the final check reports `review submission <id> does not
contain target version <id>` over a submission that does contain it. Both platforms
did this on 0.3.0. The item is there — finish by hand and confirm on the version's
state, not on the command's exit code:

```bash
mise run asc -- review items-list --submission "<submission-id>"   # 1 item, READY_FOR_REVIEW
mise run asc -- review submissions-submit --id "<submission-id>" --confirm
mise run asc -- versions list --app 6799644194                     # WAITING_FOR_REVIEW
```

A retry of `review submit` leaves an empty submission behind, which then reads as
`stale ... not exclusively usable for this version` on the next run and cannot be
cancelled (`Resource is not in cancellable state`). It carries no items and does
not reach App Review; leave it.

**It does not catch what rejected the macOS build.** An automated App Review check
reads the entitlements and refused 0.2.1 for carrying
`com.apple.security.network.server` "without matching functionality", while
`asc validate` reported zero blocking issues. The entitlement is required — WebRTC's
ICE binds UDP sockets and receives datagrams from a peer it never `connect()`ed to,
which App Sandbox counts as listening (`.claude/rules/networking.md`) — so the answer
is Apple's second option: keep it and justify it in **App Review Information**, which
is a per-version, per-platform record with a 4000-character limit and no presence in
`metadata/`. It lives only on the server, so a new version needs it written again,
and the check fires on every macOS submission that carries the key:

```bash
mise run asc -- review details-for-version --version-id <id>
mise run asc -- review details-update --id <detail-id> --notes "..."
```

Not to be confused with `testflight review edit`: Beta App Review and App Review keep
separate notes, and neither one is read by the other. A rejection's own text is in
Resolution Center, which the public API does not expose at all — `asc web review show`
reaches it, at the price of an Apple ID web session with 2FA.

Two of those answers are judgement calls, and both were decided against the two
Reachy apps already on the store rather than from first principles. Pollen's own
`Reachy Mini` (id 6766823749) sells the same community app catalogue this one
does — "browse and launch community apps instantly" — and stands at **9+** with
_Infrequent/Mild Cartoon or Fantasy Violence_ and _Mature/Suggestive Themes_,
which is a statement about what a community app might do rather than about the
app's own content. The independent `Reachy's Brain` (id 6757115923) is **4+**
with no advisories, but it ships no catalogue at all, so it is not the precedent
to copy. Hence: `USES_THIRD_PARTY_CONTENT`, because the Apps tab renders a Hugging
Face catalogue this project does not own, and every age-rating answer left at
`NONE` with an explicit `--age-rating-override-v2 NINE_PLUS` on top — declaring a
shelf position rather than asserting content the app does not contain. Both are
one `asc` command to revert. Their public halves are readable without a session:
`curl -s "https://itunes.apple.com/lookup?id=<id>"` carries
`contentAdvisoryRating`, `advisories` and `genres`; the content-rights
declaration is private and cannot be checked this way.

## The sticker pack

**The artwork is Apache-2.0, and the repository it comes from looks unlicensed.**
The sixteen characters are Pollen Robotics' "Reachies",
published under the Apache License 2.0
in `pollen-robotics/reachy-mini-desktop-app` under `src/assets/reachies/original/`
at 1024x1024 — ours are downscales of those, verified against `f520136ffe9b`.
The trap is that GitHub reports that repository as having **no licence**:
its licence file is spelled `LICENCE`, which GitHub's classifier does not recognise,
so `gh repo view --json licenseInfo` answers `NONE`
and the API's `.tree` listing is the only way to find it.
Reading that as "all rights reserved" is what put this work behind
a permission gate it never needed.

Apache-2.0 permits the redistribution and the derivative works this pack is,
commercially, so **no permission has to be waited for**.
Two obligations follow instead.
The eight reactions and the three New Year greetings are this project's own drawing,
so this licence does not cover them.
Section 4 wants a copy of the licence carried with the distribution,
the attribution notices kept, and the modifications stated —
`art/stickers/LICENSE-Apache-2.0.txt` and the provenance section of
`art/stickers/README.md` are what satisfy that,
and they name the downscale, the SVG render and the APNG re-encoding.
Upstream ships no `NOTICE`, so nothing further propagates.
Section 6 grants no trademark rights,
and "Reachy" and "Reachy Mini" are Pollen's marks —
that is the residual Guideline 5.2.1 exposure,
and it is a trademark question rather than a copyright one.
The listing already describes the app as unofficial.

**Two things ship this pack without looking like shipping.**
Merging the branch is one.
The Xcode Cloud workflow `TestFlight (Public)`
(`8B1DB81C-E3EB-48BC-B73B-763F9D431AB6`) is enabled
with a `branchStartCondition` of `main`,
so a merge archives iOS and hands it to a **public** TestFlight
with nobody having run a release command.
Pushing the branch at all is the other:
`alexey1312/reachy-mini-swift` is a public repository
and the branch adds thirty-five files under `art/stickers/`,
so the push publishes the artwork on github.com
before any store is involved.
Both are read out of the account rather than assumed —
`asc xcode-cloud workflows list --app 6799644194` prints the trigger,
`gh repo view --json visibility` prints the other half.
Both are worth knowing before the first push, whatever the licence position.

Beyond that gate the pack costs the release almost nothing:

- **A new App ID**, `com.alexey1312.ReachyMini.Stickers`,
  and it needs a one-time step through Xcode
  exactly as the widget's App Group did —
  for an unrelated reason, and the failure arrives four minutes later than it should.
  `-allowProvisioningUpdates` on a command line **cannot** create it:
  the accounts live in Xcode.app, so xcodebuild answers `No Accounts`.
  The archive still succeeds, which is what hides it.
  For the archive Xcode falls back to the team wildcard profile
  `iOS Team Provisioning Profile: *`,
  whose `application-identifier` is `J52C3SB8K5.*` and which therefore matches
  any bundle id (measured on a command-line archive — read the embedded profile
  with `security cms -D -i` if this needs checking again).
  `check-appintents-metadata.sh` then passes over that archive too.
  Only `-exportArchive` asks for an App Store profile, and there is none:

  ```
  exportArchive No Accounts
  exportArchive No profiles for 'com.alexey1312.ReachyMini.Stickers' were found
  ```

  So the sticker pack needs its App ID and its distribution profile created once —
  by opening the project in Xcode and letting Signing & Capabilities do it,
  or through `asc bundle-ids create` plus `asc profiles create`,
  which needs the API key to hold the Admin role
  (see the note in `Scripts/release-env.sh` about what a lesser key cannot do).
  The tell that it worked is a third `iOS Team Store Provisioning Profile:`
  under `~/Library/Developer/Xcode/UserData/Provisioning Profiles/` —
  the app and the widget already have theirs, which is what proves
  the local export path is otherwise sound.
  **`asc profiles list` is not where to look**:
  it does not report Xcode-managed profiles,
  so it shows only the macOS one and reads as though iOS had never been signed here.
  A codeless sticker pack shares no state,
  so unlike the widget it carries no App Group — that part was never the problem.
- **iOS only.** The extension is embedded with an `.ios` platform condition, so the
  macOS archive never sees it and the notary never has to. Do not remove that
  condition; `docs/release.md`'s notarization note explains what it costs.
- **One extension, and there cannot be two.** iOS allows a single
  `com.apple.message-payload-provider` per app, rejected at _install_ time rather
  than at build time. See `Apps/ReachyStickers/AGENTS.md`.

### iMessage screenshots

App Store Connect keeps a separate screenshot row for the Messages extension, and
`asc metadata push` never touches it — screenshots are their own command family.
The two sizes worth filling are the ones the section offers:

| Device type                      | Pixels                   |
| -------------------------------- | ------------------------ |
| `IMESSAGE_APP_IPHONE_65`         | 1242x2688 (or 1284x2778) |
| `IMESSAGE_APP_IPAD_PRO_3GEN_129` | 2048x2732 (or 2064x2752) |

The capture is a Maestro flow — `Apps/Maestro/screenshots/messages-stage.yaml`,
which stages the system Messages app and stops.
It runs through the same `Scripts/maestro-sim.sh` every other flow does,
so the simulator is resolved, booted, built for, **pinned to English** and installed
exactly as the smoke run leaves it.
That last part is not a nicety:
a capture of Messages in the wrong language
ships to App Store Connect looking like a screenshot of somebody else's app.

`REACHY_SNAPSHOT_SIM` chooses the device, so the two rows are two runs:

```bash
REACHY_SNAPSHOT_SIM="iPhone 17 Pro Max" mise run screenshots:capture
REACHY_SNAPSHOT_SIM="iPad Pro 13-inch (M5)" mise run screenshots:capture
mise run screenshots:store     # render the artboards to exact pixel sizes
mise run asc -- screenshots upload --app 6799644194 --version 0.6.0 \
  --device-type IMESSAGE_APP_IPHONE_65 --path screenshots/store
```

`screenshots:capture` passes `--no-build` by default,
because the app is normally already installed from a smoke or device run
and the compile is the whole cost;
`REACHY_SHOT_BUILD=1` forces it to build.

The reactions and the New Year greetings have no still in `art/stickers`.
An artboard names a frame of the shipped animation instead, `stickers/<name>-NN.png`,
and `Scripts/sticker-frames.py` takes it out of the pack while `screenshots:store` runs.
When the number of stickers changes, the artboards name it too:
search `screenshots/artboards` for the old number.
A version in review takes no new screenshots, so upload them before the submission.

Two things to know before shooting.
The `iPad Pro 13-inch (M5)` simulator is natively 2064x2752,
which is an accepted iPad size with no resampling at all —
whereas **no iOS 27 simulator is a 6.5" iPhone**,
so that frame has to be composed to size whatever else happens.
And the simulator will not show you the pack:
its `stickerd` surfaces no third-party pack
in either the "+" drawer or the Stickers browser,
even though `pluginkit -mAvv -p com.apple.message-payload-provider`
lists the extension with the right SDK, display name and parent.
Confirm the drawer on hardware through `mise run device` before submitting.

### Apple TV screenshots

The tvOS version has a screenshot row of its own, `APP_APPLE_TV`,
which takes 1920x1080 or 3840x2160.
`screenshots/tvos/capture.sh` makes three, of the real app connected to `sim-daemon`:
the connect screen with the robot in the list, the robot screen, and the drive screen.

```bash
mise run sim-daemon          # in another terminal; wait until :8000 answers
mise run screenshots:tv      # writes screenshots/tvos/en-US/*.png at 1920x1080
mise run asc -- screenshots upload --app 6799644194 --version-id <tvOS version id> \
  --locale en-US --path screenshots/tvos/en-US --device-type APP_APPLE_TV
```

- **No remote is pressed.** A session cannot press the Siri Remote's buttons,
  so the script launches a Debug build on the screen it wants (`--reachy-tv-stage`,
  `Apps/ReachyTV/Sources/TVCaptureStage.swift`); a Release build ignores the argument.
- **The simulator is a throwaway one, pinned to English**, so nothing a person left on theirs
  (a stored robot address, another language) reaches the store. The script deletes it on the way out.
- **The camera has no picture in these.** On this Mac `sim-daemon` registers no video producer
  (its audio source fails on the virtual default input; the root `CLAUDE.md` has the measurement),
  so the drive screen says it is waiting for the camera. That is what the app shows there,
  and it is kept rather than replaced. A capture against a real robot would show the picture.
  From daemon 1.15.0 the same daemon answers the camera's acquire with 500,
  so the drive screen says "Camera did not start" instead.
- **The waits are fixed** (`REACHY_SHOT_SETTLE`, 15 s): nothing in the app can be read from outside
  to say a screen is ready. Look at each PNG before uploading.

The Apple TV store text has a tree of its own, `metadata/tvos/`,
because the TV app does less than the phone.
Its first version could not take `whatsNew`, and from 0.7.5, the first update, the store needs it.
visionOS still has not shipped, so `metadata/visionos/` carries none.
It carries no `app-info/`, so a push manages the version text alone
and leaves the name, the subtitle and the privacy URL that every platform shares to `metadata/app-info/`:

```bash
mise run asc -- metadata push --app 6799644194 --version 0.7.2 --platform TV_OS \
  --dir ./metadata/tvos --dry-run
```

The reviewer notes are `metadata/tvos/review-notes.txt`.
No command reads that file.
Paste it into the tvOS version's App Review Information, as the notes for the other platforms are.

## The public beta

`https://testflight.apple.com/join/CGjefT9a` — the **Public Beta** group,
`c48f6abb-c178-40a2-8747-b6513add766e`, capped at 500 testers. The link is in
the README; raising the cap is one `groups edit --public-link-limit`, lowering
it below the people who already joined is not.

Uploading is not distributing. An upload reaches the internal group by itself,
because `Internal` carries `hasAccessToAllBuilds`; the public group has to be
attached per build, per platform, and each one is its own Beta App Review:

```bash
mise run asc -- builds add-groups --app 6799644194 --latest --platform IOS \
  --group c48f6abb-c178-40a2-8747-b6513add766e --submit --confirm
mise run asc -- builds add-groups --app 6799644194 --latest --platform MAC_OS \
  --group c48f6abb-c178-40a2-8747-b6513add766e --submit --confirm
mise run asc -- testflight review submissions list --build-id "<id>"
```

What review reads lives at the app level, not the build level, so it is written
once and stays: the tester-facing text in `testflight app-localizations`
(description, feedback email, marketing URL, and the privacy policy — which has
to resolve, or review fails on a 404, so **enable Pages and open the URLs
first**), and the reviewer-facing contact and notes in `testflight review edit`.

**`metadata push` never reaches those.** `betaAppLocalizations` holds its own
copy of the marketing and privacy URLs, outside `metadata/` and outside every
version, so a store listing moved to a new host leaves TestFlight on the old one
until this runs too:

```bash
mise run asc -- testflight app-localizations list --app 6799644194
mise run asc -- testflight app-localizations update --id "<id>" \
  --marketing-url "https://alexey1312.github.io/reachy-mini-swift/" \
  --privacy-policy-url "https://alexey1312.github.io/reachy-mini-swift/privacy.html"
```

The reviewer notes carry the thing no reviewer can guess — that the app needs a robot nobody at
Apple has, that the Bluetooth sheet auto-presenting on first launch hides the
Local Network alert underneath it, and that Hugging Face sign-in is the one path
that completes without hardware. Beta App Review has no demo account to give,
because the app has no accounts.

Testers see the same What to Test note per build:

```bash
mise run asc -- builds test-notes create --build-id "<id>" \
  --locale en-US --whats-new "..."
```

## Querying App Store Connect

`mise run asc` is the App Store Connect CLI with the same key already loaded —
`Scripts/asc.sh` maps the `REACHY_ASC_*` values onto the `ASC_*` names the tool
reads, so nothing is stored twice and no keychain profile exists to drift.
Everything after `--` goes to `asc`:

```bash
mise run asc -- apps list
mise run asc -- builds list --app 6799644194   # did the TestFlight upload land?
mise run asc -- testflight groups list --app 6799644194
```

`asc` resolves a stored profile before the environment, so an `asc auth login`
run by hand silently outranks this wrapper — `mise run asc -- auth status`
prints which of the two is answering. The key is App Manager, not Admin, so the
same limit release-ios.sh documents applies: it can read and submit, and it
cannot manage provisioning profiles.

The CLI also ships 23 agent skills (`asc install-skills`, pinned to a reviewed
commit) covering TestFlight, metadata, submissions and signing.

## Xcode Cloud (continuous TestFlight: iOS, visionOS, tvOS and the Mac App Store)

`Apps/ci_scripts/ci_post_clone.sh` makes a generated project buildable on
Xcode Cloud: it installs the pinned tools through the committed `bin/mise`
bootstrap and generates the workspace. Signing there is managed by Apple — no
certificates leave the account — and TestFlight distribution is a post-action
checkbox. The workflow itself lives in App Store Connect; the two scripts under
`Apps/ci_scripts/` are the whole of what this repository can review.

**It archives iOS, visionOS, tvOS and macOS, and the macOS action is the Mac App
Store half of a release only.** The notarized Developer ID zip needs the App Store
Connect key that deliberately never enters CI, so it stays local:
`mise run release:macos` makes that channel alone by default, and
`gh release upload` attaches the zip. The Mac App Store build moved to the cloud on
2026-10-26, because a local one needs an Apple ID session in Xcode on one Mac, and
that session lapsed between releases twice. The cloud passes no `ARCHS=arm64`, so
the Release configuration in `Apps/Project.swift` carries it for macOS, and
`ci_post_xcodebuild.sh` checks the archived binary with `lipo`.

**Xcode Cloud numbers every build itself, and that is the one counter.** App Store
Connect gives each cloud upload the cloud's build number (90, 121, 125, 128 — the
run numbers; Apple's _Setting the next build number for Xcode Cloud builds_), so
`ci_post_clone.sh` no longer stamps one. A Mac build must be numbered above every
Mac build before it, even across versions, and the last one uploaded from a Mac was
268, so the next build number was raised to 300 in App Store Connect → Xcode Cloud →
Settings → Build Number; no API sets it. `ci_post_clone.sh` fails a Mac build
numbered 268 or less in seconds, rather than half an hour in.

An upload from this Mac (`release:ios`, `release:macos -- --channel appstore`) needs
`REACHY_BUILD_NUMBER`: a number above every build App Store Connect holds. Raise the
cloud's next build number above it afterwards, or the cloud's next Mac build is
turned away. `--no-upload` and the Developer ID zip keep the commit count.

**A run that fails in about 20 s with no actions has lost its macOS image.**
Apple retires an image without notice, and the workflow's `macOsVersion` then reads null.
Runs 316 and 317 failed that way on 2026-11-25,
and `asc xcode-cloud doctor` said only that the run failed "without a more specific diagnostic".
Read the relationship with
`mise run asc -- api GET /v1/ciWorkflows/<id> --query include=macOsVersion,xcodeVersion`,
and list the images that run the pinned Xcode with `GET /v1/ciXcodeVersions/<id>/macOsVersions`.
The fix is a PATCH of `macOsVersion`, and its body must carry both start conditions, because the PATCH replaces them.
Read the workflow back afterwards.
Since 2026-12-25 the workflow runs Xcode 27.3 on macOS Golden Gate 27.3.1.

**`TUIST_CACHE_ENABLED=false` is exported before generating**, because
`Apps/Tuist.swift` reads it at generation time and defaults it to true. The Xcode
compilation cache answers only through the LaunchAgent `tuist setup cache`
starts, and Xcode Cloud has none — no tuist.dev session, and `bootstrap.sh` never
runs there. Without the variable the generated project carries `COMPILATION_CACHE_*`
with nothing behind them and every compile task waits out a CAS socket deadline.
The tell in the log is `CAS error: deadlineExceeded(… No such file or directory
(errno: 2))` beside `swift compiler caching requires explicit module build`.

**`ci_post_xcodebuild.sh` runs `Scripts/check-appintents-metadata.sh` against the
archive**, the same guard `release:ios` and `release:macos` run. It was the one
artifact path without it, and it is the one that ships to a _public_ TestFlight —
exactly where the 0.1.1 regression (green archive, no actions in the Shortcuts
app) would land unseen.

The remaining setup quirks — create the workflow from a local Xcode with the
generated workspace open, and never add the snapshot scheme because Git LFS is
unsupported there, so the references arrive as pointer stubs — are commented at
the top of the script.

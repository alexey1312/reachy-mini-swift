# ReachyUI

Shared SwiftUI views for all platforms (macOS/iPadOS/iOS). Depends on ReachyKit and ReachyMedia (WebRTC camera).

- Adaptive layouts, not per-platform copies; `#if os(iOS)` only for platform-exclusive APIs (Settings deep link etc.).
- `horizontalSizeClass` is unavailable on macOS — guard size-class branching with `#if os(macOS)` (always regular there).
  The root used to build a two-column `HStack` for a regular width and hide the Live tab on a compact one;
  `.tabViewStyle(.sidebarAdaptable)` does that adaptation itself, and it is iOS 18 / macOS 15, not an iOS 26 API.
  Reaching for the size class to fork a _layout_ is still a sign the layout is being forked rather than adapted.
- **There is exactly one size-class branch, in `FloatingViewportModifier`, and it is not a layout fork.** The
  viewport asks a different question: not "how wide is this" but **"does the shell draw a tab bar or a sidebar"**.
  `.sidebarAdaptable` makes that decision on the size class and offers no way to ask what it decided, so the modifier
  reads the same input and writes `FloatingViewportModel.hasTabBar`. This entry used to say nothing in the target
  branched on the size class; do not "restore" it by deleting the branch.
  - **What the flag decides has changed, and the old answer is written down here because it reads as the safe one.**
    It used to mean "is there a second place for the viewport at all": false collapsed `placement` to `.inline`
    everywhere, on the reasoning that a sidebar keeps the Live tab beside every other destination so there is nothing
    to float out of it. That is true of a **window** and false of the **viewport**. A sidebar layout still hides the
    Live tab's _content_ behind a selection, so iPad and macOS had no way to watch the robot and do anything else at
    once — while having the one thing an iPhone does not, which is width to spare. The flag now picks **which** second
    place: a tab bar gets the floating window, a sidebar gets a trailing column. Only `isEnabled` collapses everything
    to `.inline` now, and that is still the pre-window shape, `viewportIsOnScreen` included.
  - **On iPhone Duo the size class gave the wrong answer, so vertical bars are a second input.**
    The inner display is regular by regular, and in landscape `.sidebarAdaptable` draws a **vertical tab bar** there,
    not a sidebar.
    The size class sent the viewport to the column, and the inspector drew that tab bar blurred, five ghosts nobody
    can read.
    Measured on the iPhone Duo simulator (Xcode 27.1, iOS 27.1), flat and in book pose,
    in a probe of this shell and in the app itself.
    So `hasTabBar` is also true while `toolbarVerticalEdge` is non-`nil` (iOS 27.1, read by `VerticalBarReader`),
    and the inner display in landscape gets the floating window, the way the outer display always did.
    - **`.defaultTabBarPlacement(.sidebar)` was the other fix, and it was measured and declined.**
      It puts the five tabs in a 280 pt sidebar, and with the column beside it the content keeps **207 pt** of 951.
      It would also turn every iPad's top tab bar into a sidebar by default, which is a product change of its own.
    - **The inner display in portrait was not measured.** Its bars are horizontal, so the size class still picks the
      column there.
      The app cannot rotate that display itself (`requestGeometryUpdate` answers `UISceneErrorDomain` 101),
      so it is a Device Hub check: rotate, and look at the tab bar beside the column.
    - **`available(in:)` drops the tab bar's 56 pt under vertical bars, and keeps the running-app strip's.**
      The side bar lies inside the trailing inset the reader already stops at,
      while the accessory stays at the bottom: the tab's bottom inset grew from 34 to 72 pt with it up.
  - **`placement` has four cases and three hosts, so `!isInline` is no longer the overlay's condition.** `isWindowed`
    is — `.floating` or `.docked` — and the two mount points (`FloatingViewportModifier`, `FloatingViewport.body`)
    both read it. Left asking `!isInline` they draw the window **over** the column, because a column is not inline
    either. `drawn` guards on the same predicate, which is what keeps `drawnSize` and `drawnEdge` window arithmetic
    instead of switches carrying a meaningless fourth answer: a column has no corner, no edge, and a width the
    inspector owns.
  - **The column is `.inspector`, and the three things that made it viable were measured on a booted iPad, not read.**
    A ~100-line probe by the recipe below, on an iPad Pro 11 (M5) / iOS 26.4 at 834 × 1210: the inspector applied to
    the `TabView` renders as a trailing column at `hClass == .regular`, the content comes out **554 × 1099 against the
    column's 280 × 1210** — the 111 pt being the tab bar the content is inset by and the column is not, which is the
    "full height of the trailing column" a modifier outside a navigation structure gets — and a synthetic drag on the
    divider moved it **280 → 320** with the content at 514, so the sum stays 834 and the divider is live.
    - **`inspectorColumnWidth(min:ideal:max:)` is what makes it resizable at all**, which its name does not say:
      "inspectors can collapse by default, they aren't resizable by default" (WWDC23, _Inspectors in SwiftUI_). Drop
      the line and the column is fixed. The same session is why nothing here stores a width — the system persists
      what the reader drags to, and `ideal` is the first launch only.
    - **It goes on the `TabView`, never inside a tab.** Inside one it is rebuilt on every tab change, which tears
      down and remounts the `RealityView`; and only outside a navigation structure does it get the full height above.
    - **The `isPresented` binding is `.constant`, deliberately.** SwiftUI writes back through a two-way binding when
      it collapses the inspector itself, and it collapses on a width-class change — an iPad Split View resize away.
      That write would reach `setEnabled(false)` and persist "do not offer it" because a window was made narrower.
    - **The builder returns `Color.clear` unless `placement == .column`.** Neither the reference documentation nor
      that session says whether an inspector's content is evaluated while dismissed, and the cost of guessing wrong
      is the second `RealityView` this whole design exists to prevent. The guard makes the question moot rather than
      answered; it is the same shape `LiveTab` already uses.
    - **An iPad narrowed into Split View turns the column back into the window on its own**, because both forms read
      the one flag. Nothing implements that and nothing should: `.inspector` on a compact width adapts to a _sheet_,
      which is what the collapse to `rest` avoids.
    - **Applying `.inspector` collapses the iPad's large navigation titles to inline, presented or not — and that is
      accepted, not a bug to chase.** It is the modifier's mere presence: measured on `Root — viewport switched off`,
      which is the one root capture where `isEnabled` is false and the column therefore never appears at all. Its
      iPad reference still moved **28.1 % of pixels at maxDelta 255**, bounding box `x 600…2347 of 2388` — the whole
      content column shifted up by the height of a large title, with the sidebar to its left untouched. The iPhone
      reference of the same preview came back **byte-identical**, which is the control that makes the rest of that
      reading safe and the reason nothing here reaches a phone.
      This is what explains the four root captures that moved with **no viewport source at all**
      (`Root — apps need the local network`, `— dock on the apps tab`, `— no live view`, `— relay moves tab`): they
      have no column and never could, but they do have a navigation title. Predicting the column's captures and
      finding those four as well is exactly the "anything beyond the prediction is a second finding" case — do not
      re-record a wide sweep here without checking the titles first.
  - **A sidebar reads `isLiveTabSelected` nowhere, and that is a bug fix rather than a simplification.** It did at
    first, on the symmetry with the window: selecting Live handed the viewport back to the tab. A window has to do
    that because it _covers_ the Live tab's own content; a column sits beside it and never needs to — and paying the
    symmetry cost meant one `RealityView` with two mount points, which `ReachyScene/AGENTS.md` forbids outright.
    Reported as "3D does not always render after a tab switch", and instrumenting `RobotSceneView` on a booted iPad is
    what settled it. Four switches produced **four `make`s and four teardowns**, with `container.parent != nil` at two
    of the `make`s — the entity really was being reparented between scenes — one scene made and torn down **4 ms
    later**, and a running `made − gone` that reached **−1**. After the fix the same four switches produce **one**
    `make` and nothing else.
    - **That −1 is the part worth keeping.** `onDisappear` fires for a subtree whose `RealityView` `make` never ran,
      so it is not a teardown signal — which kills the obvious alternative fix of sequencing the two hosts on it. Do
      not reach for a "blank for one runloop turn" hand-over here; there is nothing reliable to key it on.
    - **Two hosts still exist behind the switch, and this is the known remainder.** Turning the column off on a
      sidebar sends the viewport back to the Live tab, which is a crossing of exactly the kind above. It is one
      deliberate action instead of every tab switch, and it animates nothing, so it has not been seen to fail — but
      it is the place to look if the symptom ever comes back.
    - **The Live tab therefore draws the controls on a sidebar**, not the picture: `ControllerScreen` inline,
      over the relay as much as on the LAN — `RemoteRobotConnection` has been a `TeleopClient` since #8,
      so the "no controls" view that once stood beside it was unreachable and is gone. Its
      `Controller` toolbar link is hidden there — pushing it would put a second `TeleopDriver` over the first. This is
      also the one arrangement in the app where the controls and the live view are on screen together: pushed as a
      screen, that `Form` covers a stream that goes on running behind it, which it did on every platform for as long
      as it shipped.
  - **`dockBleed(in:)` in the same file is the second branch on how the device is held, and it passes the same test.**
    It reads `UIInterfaceOrientation` — through `scene.effectiveGeometry`, because the scene's own
    `interfaceOrientation` is deprecated in the 27 SDK and the compiler names that replacement — and it asks neither
    "how wide" nor "how tall" but **"which end of this screen has no cutout in it"** — because that is the one thing no amount of geometry will say. iOS reports the landscape
    safe-area inset on both sides whatever side the Dynamic Island is physically on, so a docked tab reaching for the
    glass has to be told which end to reach at or it goes under the island. It forks no layout: one point moves by up
    to 62 pt, and everything else about the overlay is unchanged. A third branch owes an answer of the same kind —
    a question the size class cannot answer at all, not a screen it looks better on.
    - **The scene it asks is the one this window is drawn in**, handed down by the root as `WindowSceneHandle`
      (`WindowSceneReader.swift`). It used to be `UIApplication.shared.connectedScenes.first`, which is an arbitrary
      scene once there are two windows — Split View on iPhone Duo, or an iPad.
      The same handle gives the Hugging Face sign-in its window.
    - **iPhone Duo needs no case of its own, measured on its simulator.** Its outer display in landscape insets
      **one** side, by 84 pt — the side with the camera hole and the vertical bar (`l0 tr84` in `.landscapeLeft`,
      `l84 tr0` in `.landscapeRight`) — so the end this reads is already flush with the glass and the bleed is zero
      both ways. A reserved-region (`.occlusion`) rewrite was planned for it and dropped: there was nothing to fix.
    - **Both of its cases shipped inverted first, and nothing in this repository could have caught it.**
      `UIInterfaceOrientation.landscapeLeft` **is** `UIDeviceOrientationLandscapeRight` — the enum is defined as the
      device's with left and right swapped, and Apple's "home button on the right side" sentence documents the
      _device_ constant. Carry that sentence across and every case comes out mirrored. The unit tests cannot see it,
      because `bleed` arrives at `tabCentre` as a number somebody else decided; a snapshot cannot, because the
      stencil zeroes the safe area; and the two landscape orientations are mirror images of each other, so an
      inverted mapping is wrong in both and looks equally plausible in both. Right: `.landscapeLeft` puts the home
      indicator at the **leading** end, `.landscapeRight` at the trailing one.
    - **What did catch it is the standalone-probe harness, and this is the recipe.** A ~100-line SwiftUI app built
      with a bare `swiftc -target arm64-apple-ios18.0-simulator`, replicating only the overlay
      (`TabView` + `.overlay { GeometryReader { … } }`), drawing the tab twice — once flush with `bounds`, once with
      the bleed — over a HUD of the numbers it read. `UILaunchScreen` in its `Info.plist` is **not optional**:
      without it iOS runs the app in legacy compatibility mode at a scaled size and every safe-area figure is a lie.
      Orientation is forced through `UISupportedInterfaceOrientations` rather than by rotating the simulator, which
      needs an accessibility permission `osascript` does not have. Then `simctl io booted screenshot` and a throwaway
      `swiftc` bounding-box script over `CGImageSourceCreateWithURL` — the framebuffer stays portrait while the
      interface rotates, so the app's landscape x-axis is the image's **y**, and eyeballing that is how a 20 pt error
      gets called close enough. Measured on an iPhone 17 Pro: reader 750 × 382, `l62 r62`; the tab flush with
      `bounds` at 62 pt from the glass and the bled one at 0, in **both** orientations, with the island's own
      bounding box starting 14 pt in at the opposite end. The portrait run reproduced the 402 × 778 / t62 b34 already
      recorded in `FloatingViewportModifier`, which is what certified the probe as a faithful replica before any of
      its landscape numbers were believed.
      - **On an iPad the plist needs `UIRequiresFullScreen` as well, and the symptom is the same lie in new
        clothes.** iPadOS 26 runs an app in a resizable window by default, so the first run of the inspector probe
        measured **280 × 834 inside a window** and reported it as the screen — plausible numbers, wrong question.
        The tell is a resize grab handle in the bottom-trailing corner of the screenshot. With the key set the same
        probe reported 834 × 1210, which is the figure every conclusion here rests on. `UILaunchScreen` does not
        cover this: they are two different ways to be given a viewport that is not the device's.
        - **That escape hatch is gone in 27.** The same probe, rebuilt against the 27 SDK on an iPad Pro 11 running
          27.0, reported the same 417 pt window with and without the key — traffic lights, resize handle and all.
          So an iPad measurement there is a window measurement, and the only way to read the display is
          `scene.screen`, which the windowed run gave as 834 × 1210 against the window's 417 × 1158.
      - **The resized window costs `dockBleed` nothing, and that is measured rather than argued** (#114). Ask the
        scene for landscape with `requestGeometryUpdate` and iPadOS 27 rotates the interface inside a window whose
        shape on the display does not change — orientation as a preference, in one screenshot. The probe read
        1210 × 397 with **`l0 r0`**, so the bleed is zero at either end. The horizontal inset only exists where a
        cutout does, and that is a full-screen iPhone, where the window _is_ the display. The two orientation
        readings, deprecated and `effectiveGeometry`, agreed in every configuration reachable here.
- **Navigation is `ReachyRouter` plus two destinations.** `ReachyRootView` owns what outlives a screen and picks the
  gate or the shell; `Navigation/` holds the router, the effect cluster and the sheet stack; `Shell/` holds the five
  tabs. The five are unconditional — a tab that comes and goes forces the shell to catch its disappearance and drag
  the selection elsewhere, which is what `onChange(of: offersLiveTab)` used to do. An unavailable feature renders an
  unavailable state inside its own tab instead.
- **The Home Screen icon's menu is UIKit's, and `AppShortcutsProvider` does not fill it.** The two systems look alike
  and are not: App Shortcuts (`ReachyShortcuts`, in the app target) reach Spotlight, Siri, the Shortcuts app and the
  Action button, run in the background, and may number ten; the icon's menu is `UIApplicationShortcutItem`, holds
  four, is iOS-only, and **always launches the app**. So declaring a fourth intent puts nothing in the menu, and
  nothing in the menu runs headless. `Navigation/QuickActions.swift` owns that half:
  - The items are **installed at runtime**, from `RootLifecycle`'s `.task`, so their titles come from the one
    catalogue — a static `UIApplicationShortcutItems` entry is localized through `InfoPlist.strings`, which this app
    does not have. Price: the menu is empty until the first launch.
  - `QuickActionInbox` has a `shared` because UIKit builds the scene delegate that fills it and there is no
    initialiser to inject through. Its `Pending` carries a monotonic token: SwiftUI notices a _change_, so two
    identical taps have to arrive as two values or the second never runs.
  - A tapped command **selects the Robot tab and runs only against a connected session**.
    On a cold launch the gate is up, so the command waits in the inbox —
    `runQuickAction` peeks rather than takes — and runs when the session connects (`quickActionTrigger` carries the connection).
    It expires 30 s after the tap: long enough for the automatic reconnect to the last robot,
    short enough that "Power off" never lands on a robot connected by hand much later.
  - The delegate itself is `Apps/ReachyMini/Sources/QuickActionSceneDelegate.swift`, the only UIKit in the app
    target. Overriding the scene configuration does **not** cost SwiftUI its window — verified by installing on a
    booted simulator and screenshotting, which is the only thing that can say so.
  - **What actually got installed is readable without a long press.** SpringBoard files the items per app, so
    `strings ~/Library/Developer/CoreSimulator/Devices/<udid>/data/Library/FrontBoard/applicationState.db | grep
    SBSApplicationShortcutItem` prints each title next to its type after one launch. A build proves none of this:
    the items are written at runtime.
- **`Navigation/SpotlightIndex.swift` is a third system again, and it publishes _destinations_ rather than
  commands.** App Shortcuts put actions in Spotlight; the icon's menu is UIKit's; this files `CSSearchableItem` rows
  the index can match against words the app's **name** does not contain. It exists because Spotlight matches an
  installed app on its display name alone, and this app's name is two words one of which is "Hey" — a token so
  common in mail, messages and contacts that the app ranks under all of them. Searching "Reachy" always found it and
  searching "Hey" did not.
  - **It widens what is findable; it cannot change how iOS _matches_.** Query length, tokenization and ranking are
    the system's, and no key here overrides any of them — iOS 17/18 has been reported to ignore `keywords` for
    content items entirely ([FB17330079](https://developer.apple.com/forums/thread/781872)), which is why
    `alternateNames` carries the same list. Never write this up as the fix for a particular query; a device is the
    only thing that can say what a given query returns.
  - **The app's name is read, never written down.** `appName` reads `CFBundleDisplayName` off the running bundle, so
    the one spelling stays in `Apps/Project.swift` — the same drift `ThemeIconNameTests` guards for the icon names.
    The keyword list is that name, plus each word of it separately (which is what puts "Hey" in the index as a term
    of its own), plus one comma-separated catalogue string a translator replaces wholesale rather than translating
    word for word.
  - **A row's `uniqueIdentifier` _is_ its deep link**, so a tap goes back through the same `ReachyDeepLink` parsing
    `onOpenURL` uses and there is no second table mapping identifiers to places. `RootLifecycle.follow(_:)` is the
    one arrival path for both.
  - **`expirationDate` is set, and the default is one month.** An item left to expire takes the app back out of
    every search these words reach — silently, and long after anybody would connect it to this file.
  - `indexIfNeeded` is `@MainActor` and `index(appName:)` is not, which is deliberate: `UserDefaults` is not
    `Sendable` (`KnownRobots.defaults` needs `nonisolated(unsafe)`) and neither is `CSSearchableItem`, so the
    stamp stays on the caller's actor and the items are built and spent inside one `nonisolated` function. Only a
    `String` crosses.
  - **Nothing here is under test cover on a device, and no reference image can be.** The index cannot be read back
    through any API, so `SpotlightIndexTests` asserts the half that decides what gets written and where a tap
    lands. What a query actually returns is a device check: install, search, and search again after a language
    change, which is the other thing the stamp keys on.
- **The running-app dock is a tab accessory, and it is not a `safeAreaInset` on the `TabView`. Do not put it back.**
  It was one for five releases, on the reasoning that growing the `TabView`'s safe area would push the bar up and
  leave the strip below it — the Telegram shape. A `safeAreaInset` does not shrink the frame it is applied to, and
  that safe area does not cross into the tab bar's controller or into the tabs' hosting controllers. Measured off the
  references with a pixel diff: with the dock up, the tab's content was **byte-identical** to the dock-free capture
  for the top 63% of the frame and the tab bar was **absent from the image entirely**. With an app running there was
  no tab bar on screen at all. `ReachyTabAccessory` holds the replacement and the reason each half exists.
  - **The tab bar minimises again, and that reverses the previous entry here.** It was switched off because the bar
    shrank into the row the opaque strip occupied and the whole bar went with it. The accessory _is_ that row, so
    minimising is now the interaction rather than the thing that breaks it: `reachyMinimizingTabBar()` takes no flag.
    Nothing scrolls in a snapshot, so no reference covers this in either direction — it is a device check.
  - **The old entry read `Root — dock on the apps tab` as showing the bar where the layout puts it.** It showed the
    bar buried. When a reference is the evidence for a claim about layout, say which pixels — and see
    `ReachyDesign/AGENTS.md` on why no reference can be evidence about the safe area at all.
  - **On macOS the strip may not raise the tab's minimum size, and that is what crashed the app at Start (#188).**
    Every macOS window draws the fallback, inside two split views,
    and a minimum the strip adds becomes a minimum of the window.
    `ReachyDesign/AGENTS.md` has the measurements and the two frames that hold the minimums still.
- **The floating window and its edge tab are one view, and the morph depends on that.** They used to be two
  branches of a `switch` returning structurally different views — which gave them different SwiftUI identities, and
  nothing geometric interpolates across an identity boundary. `withAnimation(Motion.dock)` was therefore left with
  only the default opacity transition, so "collapsing into the tab" was a 0.28 s crossfade between two differently
  sized things in two places on screen. One identity animates its frame, its position and its corner radii instead
  (`UnevenRoundedRectangle` is `Animatable` and `RectangleCornerRadii.animatableData` is `VectorArithmetic` —
  compiler-checked, not assumed, which is why `Radius.flush(to:_:)` returns that type for the round case too).
  **`matchedGeometryEffect` is still ruled out** for the reason it always was: it keeps source and destination alive
  at once, and a second `RealityView` takes the robot from the first.
  - **`settling` is what keeps RealityKit out of the animation, and it is not cosmetic.** Assigning `rest` directly
    took `isStreaming` false in the same runloop turn the animation started, and `RootLifecycle` answers that
    synchronously — `viewport.setActive(false)` → `pauseStream()` on the main actor, a stall landing on the frames
    the animation was trying to draw. The geometry follows `drawn`, the mounted renderer follows `placement`, and
    they differ for exactly as long as the animation runs. Both directions want that gap: docking keeps the renderer
    mounted while it fades, undocking keeps the stream off until the window has finished growing. Every caller owes
    `finishSettling()` from the animation's completion handler — and `onDisappear` owes it as well, for the reason
    `endDrag()` is there: an animation on a subtree that is already gone may never report a completion, and every way
    into the model guards on `settling == nil`, so a missed one would leave the window unable to move again with
    `isStreaming` still true over one the reader had put away. **That one is behind `reachyPreviewMode`, and the
    references are why**: a frozen `settling` is the only static evidence about the morph there is, and adopting it on
    teardown destroyed it between captures — `Floating viewport — undocking` came back with a switcher and a spinner
    in three of its four references, the first matching byte-for-byte and the rest rendering `.floating`. See the
    previews section on why three and not four.
  - **The expansion is three properties, and they are only correct together.** `size`, `centre` and `pictureSize` each
    fork on `isExpanding`, and nothing else in the target reads it. Fork one and not the others and the window grows to
    the screen around a 160 pt picture, or centred on the corner anchor it was resting at with three quarters of itself
    off screen. No reference covers it — `isExpanding` lasts one animation and hands over to the Live tab — so this
    entry is the cover.
  - **The window's chrome goes outside the `clipShape`.** Moved inside it once, and the references named it exactly:
    the switcher capsule is inset by `Space.xs` and meets a 16 pt continuous corner, so the corner shaved it. The
    three floating captures carrying a switcher or a badge all moved and `Floating viewport — no camera`, which
    carries neither, did not. `windowOnly(_:)` is where that lives.
  - **The window's shadow is cast by a background twin of its surface, never by the subtree.** `.shadow` on the
    composite re-rasterised a live `RTCMTLVideoView`/`RealityView` on every video frame and offset tick — and it
    changed what it wrapped: the `.window` role's `.bar` material muddied to gray in the shadow's offscreen pass, and
    the chrome's overhang past the rounded corner dragged a shadow bulge along. The measurements are in
    `ReachyDesign/AGENTS.md` under the `.shadow`-over-a-material entry; 36 references moved when the twin landed,
    every bounding box hugging the window rect plus its shadow.
  - **The drag is a pure function of the gesture, and `.position` never sees it.** `dragTranslation` stores the
    translation minus the `activation` SwiftUI reported when it woke the recogniser up — that first `onChanged`
    already carries everything the finger travelled before `minimumDistance`, so taking it at face value teleported
    the window by a speed-dependent amount at every touch-down. Nothing about the screen is captured, which is what
    makes a rectangle that changes under a finger (the running-app strip arrives on a poll, 68 pt) re-clamp rather
    than drift. The live delta rides a render-time `.offset` in `DragOffset`, a modifier of its own so that
    `FloatingViewport.body` does not read `dragTranslation` and is not rebuilt per touch event; `.position` carries
    only the resting point, because it is a layout modifier and driving it from the gesture ran a layout pass over a
    subtree hosting a rendering `RealityView`. `endDrag()` hangs off `onDisappear` as well — SwiftUI can drop a
    `DragGesture` without ever ending it, and this subtree really is unmounted mid-gesture.
  - **The gesture is measured in `.floatingViewportBounds`, never `.local`.** It is attached inside the very subtree
    `DragOffset` displaces, so a locally-measured translation had the drawn offset fed back into it one frame late —
    `offset(t) = Δfinger(t) − offset(t−1)`, a non-decaying alternation: the window vibrated at frame rate, tracked at
    half the finger's speed, and the polluted `predictedEndTranslation`/`velocity` picked wrong corners and seeded
    the spring wrong. The named space (declared on the overlay's `GeometryReader` in `FloatingViewportModifier`) is
    the rectangle `bounds` and `.position` already live in and the one thing a drag cannot move. The model needed no
    change — translations reach it as pure values, which is also why no model test could have caught this.
  - **A release is decided by `predictedEndTranslation`, not by where the finger stopped.** That is what makes a
    flick enough to dock, and `Motion.absorb(velocity:)` is seeded from `DragGesture.Value.velocity` so a thrown
    window continues instead of restarting from a standstill. A spring's initial velocity is a fraction of the
    _journey_ per second, so `releaseDistance(for:in:)` exists to tell the view how long the journey is — it shares
    `resolved(_:in:)` with `dragEnded` rather than duplicating the branch.
  - **A gesture may hide the window only in the corner it already holds.** A throw whose predicted point lands
    nearest a _different_ corner is aimed at that corner, however much sideways speed it carries — a fast vertical
    flick predicts hundreds of points of x from a few degrees of drift, and used to trip the 44 pt overshoot and
    hide the window at the top of an edge. The corner-equality guard in `resolved(_:in:)` also pins the edge for
    free (a point clamped against an edge is always in that edge's half), so reaching the far edge takes two
    gestures: park in a corner there, then push out. VoiceOver's explicit "Hide at…" actions go through
    `beginDocking` and stay free to pick either edge.
  - **The switch on the Live tab is a fourth input to `placement`, not a fourth state.** `isEnabled` collapses every
    placement to `.inline`, which is the shape a regular width already had — so the tab draws the viewport,
    `isStreaming` goes false, and `RootLifecycle` needed no change at all. It is the only one of the four inputs that
    outlives the app (`FloatingViewportPreferences`, `UserDefaults.standard`, absent reads as on), and that is exactly
    what separates it from the docked tab: a tab at the edge is somewhere the window _is_, so it belongs to the
    connection, while "do not offer it" does not. **Switching it back on resets `rest` to a corner**, because
    restoring a window that was thrown at an edge returns a 44 pt tab and reads as a switch that does nothing —
    which is the complaint the switch exists to answer. It is a menu rather than a bare glyph because what a reader
    finds is a word.
    - **The menu is no longer behind `floating.hasTabBar`, and that flag now only picks the word inside it.** It was
      hidden under a sidebar on the reasoning that there was nothing there to switch off; once there is a column,
      that left iPad and macOS with a placement and no way to refuse it. One stored key
      (`floatingViewport.isEnabled`) covers both forms on purpose — a device draws a tab bar or a sidebar, never
      both, so it only ever has one second place to have an opinion about — and `secondPlaceName` picks between
      "Mini window" and "Side column" off the model, which keeps the target's one size-class branch its only one.
- **A move belongs to the robot, not to the Moves screen, and `onDisappear` no longer stops one.** It used to:
  leaving the tab killed the dance. That was indefensible next to restoring a move across a relaunch — force-quit the
  app and the dance survived, glance at the camera and it did not. `MoveActivityBar` is the strip that replaced the
  bare Stop button, because two of the four phases have no control at all: an adopted move (`/api/move/running` names
  nothing, so it says "A move is running on the robot" with no row highlighted) and the second of parking, which
  offers no Stop because there is nothing left to stop. Showing the parking phase is not decoration — it holds the
  daemon's one move slot, so a screen silent about it would claim an idle robot while it was still travelling.
  `MovesModel.rowsAreEnabled(_:)` owns the tap gate rather than the view:
  every phase in it is a phase where a play would collide with a move the daemon already has —
  stopping, parking, and a power transition, whose `wake_up` and `goto_sleep` are move tasks too.
  Before 1.14.0 the daemon runs both, and from it the second is refused; see `Sources/ReachyKit/AGENTS.md`.
- **The soundboard is two libraries on one screen, and every row says which one it is in.** `Sounds/` holds
  `SoundboardScreen` and `SoundboardModel`, pushed from the Moves tab rather than given a tab of its own — the five are
  unconditional, and "things the robot does when you ask" is the tab this already belongs to. The row is gated on
  `session.canManageSounds`, so a relayed session never offers a screen that could only report that it cannot ask.
  - **A play sends the file first when the robot is not known to have it, and that ordering is the feature.** Uploads
    live in the daemon's `/tmp`, so a restart empties them, and `play_sound` answers `{"status": "ok"}` for a name that
    matches nothing — so without the send a tap reports success into silence. `SoundboardModelTests.sendsBeforePlaying`
    asserts the order rather than the outcome, because both orders "work".
  - **`Presence.unknown` is not a fourth shade of absent.** It is what a row says when the _robot_ has not answered, and
    it exists so a failed listing never claims the robot is missing a sound. A failed load therefore keeps the device's
    library on screen as `unknown` with the reason in the error section, rather than relabelling everything
    `deviceOnly`.
  - **The rows are gated on the backend and never on `isAwake`.** A speaker is not a motor: a parked robot plays
    perfectly well, and only `play_sound`/`stop_sound` sit behind `get_backend`. Listing, sending and deleting work on a
    robot whose motors were never enabled, which is why `AsleepBanner` appears here off `!isBackendRunning` rather than
    off `!isAwake` as it does on the Moves screen.
  - **Nothing on this screen claims a sound is playing**, because no route reports it. The caption says a sound _was_
    played, and Stop is a row with a word on it rather than a toolbar glyph — a control that can never show a result
    should at least say what it does. It is gated on `isBackendRunning` like the taps above it, `stop_sound` sitting
    behind `get_backend` with nothing but a 503 to answer without one.
  - **The wobbling switch is on two screens and shares one model.** `MoveWhileSpeakingToggle` is drawn here and in
    `TelepresenceSheet`, and the `PresenceModel` behind it comes down from `ReachyTabShell` through `MovesTab` and
    `MovesScreen` as a plain `let`. Nothing reads the state back from the robot, so a second instance would disagree
    with the first forever — this is the same reason the shell owns it in the first place. The footer here is the
    sheet's own sentence, reused rather than reworded.
  - **Refresh is `.refreshable`, not a toolbar item.** The button it replaced could not show its own work: after the
    first listing `isContentLoading` is false by definition, and a LAN round trip takes tens of milliseconds, so a tap
    drew no frame at all. The system's pull gesture at least has a spinner. macOS has no such gesture, so
    `reachyRefreshToolbar` puts a ⌘R item there and nowhere else — every catalogue screen has exactly one way to ask
    again on each platform, and the two Refresh buttons the Apps and Moves screens carried on iOS went the same way.
  - **Three things here are deliberately uncovered by any reference**, each for a reason already written up elsewhere in
    this file: the `fileImporter` sheet and the delete `confirmationDialog` both capture as nothing, and the two
    `ControlWidget`s are WidgetKit, which the snapshot suite never exercises. The confirmation _copy_ is model-adjacent
    and is asserted in the screen's own tests instead; the controls are a built-metadata check plus a device install.
- **The emotion wheel is Pollen's emotions library on eight families and three strengths** (`Emotions/`).
  The dataset names its recordings and says nothing about them,
  so `EmotionCatalogue` is this app's own reading, keyed by the name without its trailing number:
  a `sad3` added later joins `sad1`, and a name the table does not know is a gesture under the wheel.
  `EmotionWheelTests` holds that every recording of the library as listed on 2026-11-30 lands in one place,
  and that no stem in the table is dead.
  A tap plays one move of the cell at random, through the move slot the Moves screen uses,
  so the gate is the same one (`MovesModel.robotTakesAPlay`).
  A play waiting for the daemon is the session's (`RobotSession.isStartingMove`), not a screen's:
  with a flag on each screen, a play from the wheel and one from the list both found the floor clear.
  The disk cache puts the library on screen first, and the robot is still asked once per visit,
  as the Moves screen asks over a warmed library.
  A load failure has a slot of its own, so a Stop that clears a play failure does not bring the spinner back.
  The label in the centre is a square inscribed in the hole, so a long move name stays off the strongest ring.
  Each cell is a button with its sector as its hit shape, so VoiceOver reads it as a family and a strength.
  The entry is a toolbar item on the Moves screen, beside the soundboard's, and it moved every `Moves —` reference.
- **`.unreachable` belongs to the shell, not the gate.** Only `.idle` and `.connecting` show the gate. A network blip
  must not pull the tab bar out from under a finger, and the robot screen already reports the state in place.
- **The gate's fork has progress conditions, and they only ever delay.** For `.connected`, `isConnectedEnough` waits
  until `progress.displayed` has caught the session and `progress.holdsGate` is false. Crossing that line throws the
  gate's whole subtree away, so the equality check keeps the child phase observer alive long enough to see the final
  transition, and the hold then keeps its three checkmarks on screen — on a local network the stages can resolve in
  tens of milliseconds and otherwise read as an unexplained flash. `.unreachable` bypasses both conditions: it is a
  later network blip that belongs to the shell and must never resurrect the gate.
  `ConnectProgressModel` therefore lives in the root, not in the gate: it holds each stage on screen for a floor of
  `dwell`, holds one further `dwell` after the last frame, and releases on a `maxHold` ceiling that depends on
  nothing. At `dwell: .zero` it never holds at all, which is what every preview injects and why the reference images
  behave as they did before it existed.
- **Anything conditional on "an attempt is running" mounts and unmounts every 10 s.** The candidate sweep beats on
  that period and an automatic attempt falls back to `.idle` rather than `.failed`, so the phase walks
  `idle → handshaking → idle` forever while nothing answers. This was a reported bug — the screen visibly compressed
  and expanded — and it had **two** sources, not one: the connection stepper as a form section, and the `robotError`
  section, because `beginAttempt` clears `robotError` while `failAttempt` sets it for automatic attempts too (its
  `guard !automatically` comes after the assignment). Fixing only the first leaves the symptom intact. The rail is now
  mounted for the whole life of the gate, its detail slot reserves one caption line whether or not there is anything
  to say, and `robotError` is shown only once `automaticConnectionAllowed` is false. Before adding anything to this
  screen, ask what it does on that heartbeat. **`.disabled(!phase.acceptsConnectionChoice)` is on that heartbeat too**
  — the Hugging Face segment carried it and went dead every 10 s under a finger, which is the third instance of the
  same bug and the reason `YourReachiesSection` is now the one segment nothing disables: a robot on the relay is not
  on this Wi-Fi, so a sweep of this one says nothing about whether it can be reached.
- **Privacy permissions are one screen and four in-place refusals, and the split is deliberate.**
  `Settings/Permissions/` holds the overview: `PermissionsScreen` reports Bluetooth, Local Network and
  the microphone, and offers each one an action. Its governing rule is that **opening it must never raise
  a prompt** — `refresh()` reads only what can answer without asking, and every prompting path is behind a
  button. Bluetooth is the awkward one: there is no `requestAuthorization` for it, so "Allow" builds a
  short-lived central, which is exactly what `CoreBluetoothTransport` says to do only behind a screen that
  has explained itself. This screen, with a "why" under every row, _is_ that screen; opening it still is
  not. It is reachable from Settings **and** from the gate through `router.showsPermissions`, because the
  Settings tab does not exist until a robot has answered and two of the three permissions are what
  answering takes. A `Button` and a sheet rather than a `NavigationLink`: `PreviewScene.connection` has no
  `NavigationHost`, and adding one would put an empty large-title bar on all thirteen references.
  `PrivacySettingsLink` is the one deep link — the same six lines used to sit in three screens, each under
  `#if os(iOS)`, so on macOS a refusal was reported with **no way at all to act on it**. It is `public`
  only because `DeviceCheckView` calls it. And the Local Network banner now lives in
  `ConnectionScreen.privacySection`, outside the route segments, for the reason `setUpSection` is: it used
  to sit in `NetworkRobotsSection`, where only one of the three routes could show it, while the manual
  address — where a blocked user goes next — failed just as silently.
- **Help & support is one screen with two ways in, for the reason the permissions screen has two.**
  `Settings/HelpSupportScreen.swift` lists Pollen's pages about the robot and this app's own pages
  in two sections, because a robot problem belongs to Pollen and an app problem to this repository's issues.
  Settings pushes it, and the gate presents it as a root sheet (`router.showsHelp`),
  because the reader whose robot never answered has no Settings tab.
  Every address is in `SupportLinks`, and `SupportLinksTests` checks that the two pages of this app's site
  still have a source in `docs/`.
  `PreviewScene.connection` passes no `showHelp`, so the gate's references did not move.
- **The gate has three segments and it had four; the typed address is not one of them.** `Local`, `HF`, `Simulator` —
  short because four segments of prose truncate on an iPhone, and a segment nobody can read is a segment nobody
  opens. What went was `Manual`, into the foot of `Local`, and the argument is that it was never a fourth _way_ to
  reach a robot: it answers the same question the sweep does, and the reader who needs it is the one watching that
  list stay empty — which is the worst possible moment to send someone hunting through tabs.
  `NetworkRobotsSection`'s own footer had been saying "or enter its address below" the whole time it was a segment
  away. Consequences worth knowing before touching either: `ManualAddressSection` keeps its name and its `disabled`,
  the three `Connection — manual address` previews are now captures of the **default** segment, and
  `SmokeTests.testColdLaunchShowsConnectGate` queries these labels by name in English.
- Leaves stay injectable rather than reading the router: `ConnectionScreen.showRemoteRobots` is optional because its
  absence is what hides `YourReachiesSection` in previews. The router is the shell's business.
- All robot interaction goes through `RobotSession` / `RobotBrowser` from ReachyKit — no direct URLSession here.
- Screen logic belongs in a `@MainActor @Observable` model beside the view (`MovesModel`, `LogConsoleModel`), covered
  by `Tests/ReachyUITests`; the view stays thin. `@Observable` does honour `didSet`, so derived caches can live there.
- **The threshold is a second step, not a second line.** A view earns a model when it coordinates a call that reads
  something back (`WiFiSettingsModel.forget` re-reads the list), when it reports a failure to the user, or when it
  derives text from what the robot said. Pure display state stays in the view's `@State`: which sheet is up, which
  dialog is confirming, which disclosure is open — `WiFiSettingsCard` keeps `confirmingForgetAll` and `joining` and
  nothing else. A model that only copies session properties buys nothing, which is why the many views reading
  `session.snapshot` directly are right as they are.
- **The seam is a closure with a default, not a protocol.** `WiFiJoinModel`, `WiFiSettingsModel` and
  `RobotHFLinkModel` take `typealias Forget = @MainActor (RobotSession, String) async throws -> Void`, defaulted to
  the session call. A test then drives the model with no stub client, and previews seed it through
  `#if DEBUG static func preview(…)`. That costs less than a protocol and adds no conformance to `RobotSession`.
  It also catches what a recorded image cannot: the second call, the `defer`, and the branch that must _not_ run —
  `RobotHFLinkModelTests.doesNotRereadASkippedRelay`.
- **A model reaches its view as an optional argument the init defaults.** `model: WiFiSettingsModel? = nil` with
  `_model = State(initialValue: model ?? WiFiSettingsModel())`, and the init is `@MainActor`: a defaulted argument
  whose value is main-actor-isolated compiles in the SwiftPM targets and not in the `Apps/` ones (`MaintenanceCard`
  carries the same note). Adopting the argument into `@State` is also what makes the `.sheet` rule below survivable.
- **A model must never be constructed inside a `.sheet` content closure.** SwiftUI re-runs that closure on every
  update of the view the sheet hangs off, so the model is silently replaced by a fresh, empty one — and `.task` does
  not run a second time, so nothing refills it. `RootSheets` hangs off `ReachyRootView`, whose body reads
  `session.phase`, and the candidate sweep walks that `idle → handshaking → idle` every 10 s: "Your Reachies" listed
  the account's robots and then swapped them for a permanent spinner within seconds of opening. The model now lives in
  the root's `@State` and `YourReachiesScreen` adopts it into `@State` of its own, the way `HFAccountSection` already
  did — which is why the sign-in card never showed the same symptom despite being built the same way. The rule reads
  the same for `NavigationLink(destination:)` and for anything else that takes a `@ViewBuilder` the parent re-runs.
- Content catalogues use `contentLoading(isPresented:title:)` for their initial or uncached load. The model must
  distinguish "never answered" from a real empty result and expose loading before `.task` gets its first turn, so the
  first frame never lies with an empty-state. A refresh keeps any rows already on screen; only a request with no data
  gets the centred, lightly robot-themed label. Every such state gets a frozen preview and recorded snapshots.
- `Section` has no title-plus-footer overload: `Section("X") { … } footer: { … }` fails to compile with a misleading
  "generic parameter 'Content' could not be inferred". Either `Section("X") { … }` or the full
  `Section { … } header: { Text("X") } footer: { … }`.
- A container view taking a closure argument _and_ two trailing `@ViewBuilder`s trips SwiftLint's
  `multiple_closures_with_trailing_closure`. Pass the extra behaviour as a child view instead
  (`OnboardingBackButton`), not as a third closure.
- `background(_:)` defaults to `ignoresSafeAreaEdges: .all`, so a full-bleed backdrop also paints the inset the
  floating tab bar sits in — bottom on iPhone, top on iPad. That bar is glass and renders whatever it finds there, so
  it turns dark on that one tab, a frame behind the switch. Neither viewport paints a backdrop any more: the 3D scene
  and the camera's letterbox both take the system background, so the chrome over them stays legible in both
  appearances. **Do not pin a colour under adaptive chrome** — every such backdrop drags a pinned foreground along
  with it, and then neither half can be removed alone. The Live tab's `Color.black` forced
  `toolbarColorScheme(.dark)` to keep the title readable (drop one and the title goes white-on-white or
  black-on-black); the camera's forced a white `Connecting…` for the same reason. `RTCMTLVideoView` clears its own
  unfilled area, so the video never needed the SwiftUI backdrop — that one only ever painted the safe-area insets.
  **The camera's status is the exception that proves it: it carries a surface of its own, and an adaptive one.**
  Before its first frame the renderer draws nothing,
  so the connecting, waiting and stalled states read against whatever the host put behind the pane —
  and `PreviewScene.pane` puts a pinned black there, where they recorded black on black.
  A `.window` surface under the status, and only while the stream is down, reads the same on any host;
  a forced dark appearance would have been the white `Connecting…` again.
- **A representable wrapping a renderer owes SwiftUI a `sizeThatFits`, and the reference images cannot tell you it is
  missing.** `RTCMTLVideoView` reports the _stream's_ frame size as its intrinsic content size, and without a
  `sizeThatFits` the default forwards that through `systemLayoutSizeFitting` — so `CameraVideoView` sized itself to
  whatever resolution WebRTC happened to be sending, and this file's `.frame(maxWidth: .infinity, maxHeight:
  .infinity)` centred the result. On a landscape iPhone that was a ~140 pt picture in the middle of an 874 pt screen,
  with `CameraViewport`'s bottom `safeAreaInset` stacked under it, so the joystick came up off the bottom edge too.
  **Every `Camera —` reference passed throughout**, and had to: a preview session carries no track, the video frame
  size is zero, and a view with no intrinsic size takes the proposal — the exact case the bug does not occur in. It
  returns the proposal explicitly now, which is why adopting it moved nothing. The rule generalises: a headless
  capture of a renderer certifies the layout around an _empty_ rectangle, never the rectangle.
- **A `safeAreaInset` on a viewport costs a fixed number of points of _height_, and a landscape iPhone has 402 of
  them.** The entry above was fixed and the same complaint came back: a tiny picture in the middle of a landscape
  screen, measured at 145 × 80 pt. `sizeThatFits` was working — `CameraViewport`'s bottom inset was taking
  140 (`JoystickPad`) + 2 × 16 (`.padding()`) = **172 pt**, and the navigation and tab bars the rest, so the camera
  was filling ~86 pt of height perfectly correctly. Nothing about the code says "landscape"; the constant is the same
  in both, and 172 out of 874 is invisible while 172 out of 402 is two thirds of the screen. **The two bugs are
  indistinguishable from a screenshot**, which is why the fix is arithmetic and not inspection: compute the rectangle
  the renderer is handed, then aspect-fit the stream into it and check the number against the image.
  The controls are an `overlay(alignment: .bottomTrailing)` now, and **all 318 snapshot tests passed with the move,
  0 of ~1100 references rewritten** — predicted from the arithmetic before the run and then measured: the pad's own
  rectangle is `bottom − 156 … bottom − 16` in either form, and the two phases that could have disagreed never
  overlap (a `safeAreaInset` whose builder returns `EmptyView` reserves nothing, and `teleopControls` is empty in
  every phase except `.streaming`, which is the one phase `status` is empty in). `LiveTab` still declines
  `ignoresSafeArea`, and the reason survived the change — an overlay is bounded by what it is applied to, so a
  full-bleed viewport would put the pad under the tab bar.
  `TeleopPadCluster` owns the shared driver lifecycle; camera and scene provide only their visibility gate and
  factory. `ViewportContent` forwards the factory to the scene only for simulated sources, where the model is the
  robot being driven rather than a mirror of a LAN robot.
- **Every `.sheet` in this target ends its content with `reachySheet()`, and a new one owes the same line.** On macOS
  a sheet is laid out at its content's ideal size, and every sheet here is a `Form` or a `ScrollView` under a
  `NavigationStack` — none of which has an ideal width — so AppKit picks something cramped and clips. There are nine
  of them; the modifier declares the width and measures the height, and `ReachyDesign/AGENTS.md` carries the
  reasoning along with the two shapes it had before that, both of which shipped. **No snapshot can catch a missing
  one** — the suite runs on an iOS simulator, where the modifier does nothing.
- **Every `Form` in this target names `.formStyle(.grouped)`, and the one that did not was reported as a sheet bug.**
  macOS defaults a `Form` to `.columns`, which puts each label in a right-aligned leading column — and inside a sheet
  that column was laid out past the leading edge, so `HFSignInScreen` rendered "Remote access" as "mote access" with
  its sentence cut off on the other side. It looks exactly like a sheet 100 pt too narrow, and widening the sheet
  hides it without fixing it. **Nothing here could have caught it**: iOS renders a `Form` grouped whether the style is
  named or not, so the references say the same thing either way — expected to move nothing, and not yet confirmed by
  a full run.
- **`ASWebAuthenticationSession` has two main-actor traps, and only one is visible in the source.**
  `presentationAnchor(for:)` is `nonisolated` and AuthenticationServices calls it from a queue of its own, so
  `MainActor.assumeIsolated` there is an assertion rather than a hop and takes the process with it — decide the
  anchor on the main actor before `start()` and hand it back. The second has nothing to grep for: the completion
  handler is written inside a `@MainActor` method and the ObjC block parameter is not `@Sendable`, so Swift 6 infers
  the enclosing isolation and wraps it in the same `dispatch_assert_queue` **even though its body touches nothing
  isolated** — which is why removing the explicit `assumeIsolated` fixed nothing and the crash came back unchanged.
  `@Sendable` on the closure is the fix; hopping is not available (the requirement is synchronous) and a
  `@preconcurrency` conformance only inserts the same check. The root `AGENTS.md` has how to find either one in the
  log, because neither leaves an exception.
- **A modifier around a `Button` or a `Menu` sets neither its appearance nor its click target** — both belong to the
  control. Wrapped around one it draws the disc in the right place while macOS draws the button's own rectangle
  around the glyph inside, and only that rectangle answers a click. A `Button` takes a `ButtonStyle`, whose body
  _is_ the button; `ViewportControlButtonStyle` is the worked example and `viewportControlLabelStyle()` is named for
  where it may go. **State the size and the shape, never derive them from the glyph**: `Circle` insets to the
  shorter side, so anything wider than it is tall overhangs the disc drawn around it — at `.title3`
  `slider.horizontal.3` is 35 × 31 against `ellipsis.circle`'s 33 × 33 and `mic.slash`'s 31 × 34, which is three
  diameters and two overhangs, reported as a stray line across one button. The same mistake has a toolbar spelling:
  a toolbar sizes its chrome around a **15 × 15** symbol, so a 26 pt avatar deformed the item's glass into a shape
  neither round nor a capsule, and two attempts at the _shape_ moved it without settling it.
  - **A `Menu` is measured, not guessed.** Painting a background straight onto the menu makes the rectangle drawn
    the control itself, and therefore its hit area: `.borderlessButton` discards the label's layout entirely,
    `.menuStyle(.button)` imposes **39 × 17** of its own, and only the default style plus `.buttonStyle(.plain)`
    honours the label's **36 × 36**. So "just use the same `ButtonStyle` as the buttons" cannot work for a menu.
  - **`ImageRenderer` measures SwiftUI layout and lies about anything AppKit-backed.** It reported 36 × 36 for a
    `Menu` spelling that was visibly smaller in the app, which sent one fix in the wrong direction. The macOS twin
    of the iOS probe above is the answer: a borderless `NSWindow` holding an `NSHostingView`, positioned at
    `screen.frame.maxY - height - inset`, then `screencapture -R x,y,w,h`. **AppKit's origin is bottom-left and
    `screencapture`'s is top-left**, which is what makes the first capture come back showing the desktop; key the
    background to a colour nothing else uses and read the bounding box. `screencapture` needs Screen Recording
    permission, and the window of an app under Stage Manager cannot be captured at all while it is in another stage.
- Deployment floor is iOS 18 / macOS 15 (`Package.swift`, `Apps/Project.swift`), set by `RealityView`.
  `ScrollPosition`, `onScrollPhaseChange` and `onScrollGeometryChange` are available; the zero-height sentinel row in
  `LogConsoleScreen` predates the bump and is not a required pattern.
- **A `@State` property assigned in `init` is declared without a default, and that convention is what made TN3211 a
  non-event here.** Xcode 27 initialises `@State` lazily — back-deployed to iOS 17 — so a default expression runs at
  the property's first _access_ rather than at the view's construction, and the shape it breaks is a property that
  has both a default **and** an `init` assignment. The audit found **none**: all 58 `_x = State(initialValue:)`
  assignments in `Sources/` and `Apps/` belong to properties declared bare. Do not "tidy" a type annotation into a
  default on one of them; that is the bug, and it is silent.
  - **What the audit did change is one default that read mutable global state**: `ConnectionScreen`'s
    `awaitedHardwareID`, which reads `KnownRobots.pendingProvisionedHardwareID` — a value `RobotSession` clears on the
    handshake, so a deferred read is a banner that never appears. It is assigned in `init` now, beside `manualInput`,
    which reads `KnownRobots.lastAddress` from the same position. **The rule generalises past `@State`**: a default
    that reads global state is a default whose evaluation time is part of its meaning.
  - **The other two computed defaults were checked and deliberately left alone.** `ReachyTabShell.presence`
    (`PresenceModel()`) and `RobotScreen.powerOff` (`RobotPowerOffModel()`) construct a fresh model and read nothing,
    so lazy construction is strictly cheaper and observably identical.
    `RobotScreen.powerOff` has since moved into `init`, beside `health`,
    so a preview can hand it a startup app the screen would otherwise read from the daemon;
    its default is `nil`, resolved to a model that reads nothing, so the reasoning holds —
    and `nil` rather than `RobotPowerOffModel()` because a main-actor default fails the `Apps/` build.
  - **Nothing pins any of this, and no test could.** `@State` initialisation order is not reachable from a unit test,
    and the banner has no reference image. This entry is the cover.
- **The UIScene launch requirement is declared in `Apps/Project.swift` and belongs to `QuickActionSceneDelegate`.**
  SwiftUI's `App` has always been scene-based, but adoption is an Info.plist key and Tuist's `.extendingDefault` does
  not supply one. The manifest carries `UIApplicationSupportsMultipleScenes: false` and **no** `UISceneConfigurations`
  — the app builds its own configuration in `application(_:configurationForConnecting:)` to name the delegate, and a
  listed configuration would disagree with it. The widget extension is an appex, not an app, and the requirement does
  not reach it.

## The introspection tree

A Debug build started with `--reachy-introspect <port>` serves its screens as a tree
(`docs/adr/0007-introspection-tree.md`, `.claude/skills/drive-app`).
The kit and its rules are in `Sources/ReachyIntrospection/AGENTS.md`.
The nodes of this target are in `Sources/ReachyUI/Introspection`, all inside `#if DEBUG`.

- **A node needs a model, and `@State` is out of its reach.**
  `ConnectGateModel` exists for that reason: `ConnectionScreen` held eleven `@State` properties
  and its actions were private methods of the view.
  A further screen pays the same price before it gets a node.
- **The screen owns `ConnectGateModel`, and the root does not.**
  The root lives for the whole run, so a root-owned model would bring a gate back after a disconnect
  with the old address and an open Developer disclosure.
  The screen registers its model with `.introspected(_:)` when it appears.
  The registry holds it weakly, and is in the environment only below `RootIntrospection`:
  a preview and a snapshot have none, so the modifier does nothing there.
- **The fork of the tree is the fork of `ReachyRootView.body`**, asked through
  `ConnectProgressModel.releasesGate(for:)`.
  Change one and change the other.
  A root sheet comes first in the tree, because a sheet covers what is under it.
- **A node writes the condition of each control a second time.**
  `submit` is offered while the address parses, and `startSimulator` while the disclosure is open
  and the phase accepts a choice.
  When a `disabled` changes on the screen, change the matching line in the node.
  `IntrospectionGateTests` holds the five controls with an `AccessibilityID` to five actions
  (`ConnectGateModel.actionForControl`) and notices nothing else.
- **A node's state is a private `Encodable` struct beside the node.**
  A domain type does not become `Codable` for this, because it then looks fit for `JSONCodec.stored`.
  `ConnectionPhase.introspectionName` is a name for an agent to compare, and not a caption.
- **A test with no view does the view's one line of wiring.**
  `ConnectionScreen` hands each phase to `ConnectProgressModel` in an `onChange`,
  so the journey test calls `progress.observe(session.phase)` in its wait.
- **Not covered:** the screens inside the tabs, Forget, the row for a daemon on this Mac,
  `DaemonUpdateScreen` and the first run.

## Reachy's face

`ReachyFaceState` picks the pose of `ReachyFace` (ReachyDesign) from the session and the conversation.

- **The first matching row wins, and an unknown state is `neutral`.**
  A motor mode that the robot does not name is `neutral` and not `asleep`,
  and a turn that the app did not report is `neutral` and not `ready`.
  `ReachyFaceStateTests.rowsInOrder` goes red when a row moves.
- **`waking` and `settling` say only that the app waits**, because `powerTransition` is set on the tap.
- **The sound is the speaker's of the pose, and each speaker has a slot** (`ReachyFaceState.Voices`).
  The conversation app sends the microphone's level while Reachy speaks too.
  In the one slot of `ConversationModel.level` the two take turns, and the quiet one pulled the face down.
- **A feed that stops is silence.**
  A muted app sends no zero, so `ReachyFaceMotion` lets a level go after 0.3 s with no new one.
  Its floor for the noise of a room is a guess until somebody measures it on a robot.
- **On the conversation screen the strip keeps one height through every turn**,
  and is `neutral` when no conversation is live and `lost` while the robot is out of reach.
  It is absent in a compact height, where an iPhone in landscape has no room for it beside the keyboard.
  Its surface is `.page`, up to the top of the screen:
  a scrim is a glass bar and draws white in a dark reference,
  and without the top edge the lines that pass under the strip come out again behind the title.
  **That is why the title of this screen is inline.**
  A large title is drawn under the content, and a surface up to the top edge covers it:
  the title was gone from 17 captures at the first attempt.
- **On the Robot tab the face is in the Link row, and not in the power row.**
  The power row gives its place to a spinner while the robot wakes up,
  which is the moment that the face has the most to say.
  Beside the face a long state goes under the title (`RobotLinkRow`):
  the German title broke inside its one word.
  The round trip keeps the room of three digits, or a row that just fits changes its layout at each poll.
- **On the gate it is in the "Searching…" row and always `searching`.**
  The phase walks `idle → handshaking → idle` every 10 s, so a pose that followed it would start again on that beat.
- **At the end of the first run it jumps only for a robot that is awake**, because the reader can skip that step.
- **An empty list with nothing wrong is `EmptyListView`**, with the face.
  A failure, a filter, a search and a relay limit keep `ContentUnavailableView` and a symbol,
  because a calm face there says that all is well.
  "Nothing to show" on Discover has the face also when the reader hid every author:
  the design names that state, and its text gives the reason.
  Moves asks `MovesModel.isLibraryEmpty`, because a library that failed to load has no rows either.
- **A transcript line that grows keeps the identity of its row** (`TranscriptEntry(_:replacing:)`).
  Conversation app 1.2.0 sends the whole line so far in each frame,
  and with a new identity for each frame the sentence faded out and in while the reader spoke.
- **The emotion wheel lights a sector only for a move that has a name and is in the emotions dataset**
  (`EmotionCatalogue.cell(playing:)`).
  The robot does not name a move that another client started, so nothing lights for it.
  The preview named the dances library until the light came, and lit nothing.

## The joystick's rotation zone

`JoystickMapping` and `TeleopDriver` live in `Sources/ReachyTeleop`, which the TV app links too.
The notes stay here, beside the pad that draws them.

`JoystickMapping` splits the pad with a **vertical line** at `±rotationThreshold`, not with a radius and not with a
sector, and the reason is the handover: that same line is where head yaw reaches its full lead, so the head stops
moving out exactly as the body starts. A radial zone parts the two — a push into the corner is far from the centre
while its sideways component is not, so the body would begin turning under a head still halfway through its own
travel. A sector rule (`|x| > |y|`) has the opposite problem: crossing its 45° edge at full deflection would drop the
rate from most to nothing, so the taper it would need to be jolt-free leaves a boundary too fuzzy to draw or to tick a
haptic on.

- **The daemon measures the head from the base, not from the torso, and `TeleopDriver` is the one place the two are
  composed.** The Stewart platform is handed `yaw − body_yaw` — proven by running the shipped IK rather than read off
  a doc: `(head 30°, body 30°)` comes out bit-identical to neutral, and `(head 0°, body 30°)` identical to
  `(head −30°, body 0°)`. So a head sent at a fixed angle while the body turns holds its **absolute** direction and
  visually unwinds from the torso: the camera stopped panning at the exact moment the robot started turning, which is
  what this shipped for five releases. Every angle in `JoystickMapping` is therefore body-relative — the only frame a
  pad centred on the torso can mean — and `TeleopDriver.target.yaw` is that plus `target.bodyYaw`, written in one
  place (`worldYaw`). `target` is `private(set)` to keep it one place: `@Bindable` would otherwise hand
  `$driver.target.bodyYaw` to the next slider, which is the same bug in a second place. The composition is exact
  (`rpy` is `Rz·Ry·Rx`, so the body's yaw factors out on the left) and stays exact only while `x` and `y` are zero —
  they are world-frame too, and driving them needs `Rz(bodyYaw)` applied to the pair.
- **The second half of that bug was invisible, and it was a limit.** The daemon also clamps body yaw so
  `|head − body| ≤ 65°` (`max_relative_yaw`), so a head pinned at −40° forever meant the body stopped near ±105°
  rather than the ±180° the client was integrating toward. Composed, that difference never exceeds `headAngle`, the
  clamp goes inert, and the whole of `TeleopDriver.bodyYawLimit` — the URDF's own ±160°, mirrored here because the
  head's world yaw is computed from it — becomes reachable. `staysInsideTheRelativeLimit` is what holds it.
- **The head on the wire stops 18° short of the back**, and the driver does not know it:
  `TeleopTarget.wireYaw` limits the frame that a channel sends, and `target.yaw` stays what the pad asked for.
  So at the body's ±160° a thumb back at the boundary gets 2° of lead and not 20°.
  The daemon's clamp loses the side past that angle and swings the body (`.claude/rules/daemon-api.md`).
- **`headRecentring` decides where the head sits during the turn, and it is a feel constant.** At 1 the head gives its
  whole lead back across the zone, so a held deflection leaves the camera looking straight down the torso; at 0 it
  keeps the lead for the whole turn. The cost of 1 is that world head yaw is a tent in thumb travel — crossing the
  boundary hands 40° back before the body has moved, so the camera swings against the push and the body needs
  `headAngle / maxBodyYawRate` to repay it. Only the robot settles that; the knob is one number.

- **The threshold was 0.7 and is 0.5, because on a round pad 0.7 sits outside the diagonal.** The rim only reaches
  `|x| = 0.7` within 45.6° of level, so a thumb pushed hard left and slightly up was against the edge of the pad with
  the robot not turning — reported as the zone being "strictly left and right", which is what it was. At 0.5 the
  boundary is 60° off level and the slice covers two thirds of each side of the pad. It costs head-yaw resolution
  (the full ±`headAngle` now arrives at half travel) and, like every constant in the teleop path, it is a guess until
  someone feels it on the robot.
- **`mapping.rotationSide(_:)` is what the pad shades, and it is defined as `bodyYawRate != 0`.** The pad used to
  carry its own copy of the predicate; a lit slice that did not turn, or a turn under an unlit one, is now
  unrepresentable rather than merely untested.
- **The slice is drawn by intersecting the disc with a half-plane, not by sweeping an arc.** `Path.addArc` would have
  to be handed the right winding for a y-down space to keep the near side rather than the far one, and getting that
  backwards renders the complement — a mistake no test catches and only a simulator shows. The intersection is
  correct by construction and cannot drift away from the mapping's boundary.

## A game controller (#160)

`GamepadMapping.swift` and `GamepadTeleop.swift` in `Sources/ReachyTeleop`, and `GamepadLegendSection.swift` here.
On tvOS the hub also takes the Siri Remote (`Sources/ReachyTeleop/AGENTS.md`).
A controller is one more writer of the target the pad and the sliders already write,
so the slew limiter and the daemon's limits apply unchanged (project rule 2).

- **The right stick is the pad, not a second mapping of it.**
  It produces a `JoystickDeflection` and `TeleopDriver.steer` runs it through the same `JoystickMapping`,
  rotation zone and ticker included,
  so a stick held at its side turns the body exactly as a thumb at the pad's rim does.
  The right stick because that is where a controller's camera lives, and where Pollen's desktop app puts its look.
  Its left stick drives the head's `x` and `y` there, which this client does not:
  those are world-frame and would need the body's yaw composed in (the rotation-zone section above).
  So the left stick and the d-pad turn the body and raise the head, the shoulders roll it, the triggers move the antennas,
  and the right face button resets — named by position, because the letter differs on every make.
- **Only a change is reported, and that is what lets a controller sit beside the screen.**
  A stick resting at centre would otherwise send `.zero` every tick and snap the touch pad back under a finger,
  and triggers at rest would zero antennas a slider had set.
  What is held — the turn, the lift, the roll — is an amount per tick instead,
  and it stays inside the matching slider's range (`TeleopDriver.heightLimit`, `.antennaLimit`):
  an integral the daemon truncated would wind up, and the opposite button would spend as long bringing the head back.
- **One controller, one owner, which is why `GamepadTeleop` is shared.**
  An iPad under a sidebar shows the Controller screen and the viewport column's pad at once,
  each with a `TeleopDriver` and a channel of its own.
  A finger lands on one; a controller would reach both.
  Surfaces claim it through `gamepadTeleop(_:priority:standDown:isActive:)`,
  the Controller screen outranks a pad over the picture,
  and a hand-over releases the old owner's look so a stick held through it does not leave that body turning.
- **Every way the controller leaves a driver releases a look it was holding** (`letGo(of:)`) —
  a hand-over, the surface going away, the robot falling asleep, the controller disconnecting.
  A look held into the rotation zone is the one input that outlives the hand,
  because the driver's own ticker keeps turning the body until something sends `.zero`;
  a touch pad gets that from the finger lifting, a controller has to be given it.
  A look that was already centred is left alone, since it may be a finger's.
- **It polls, at 60 Hz, only while a surface claims it, the scene is active and a two-stick controller is connected.**
  A change handler fires when a stick moves, and a held turn is the case where nothing moves.
  The scene gate is the same hazard again: the system stops delivering a controller's input in the background,
  and a stick last read as held would go on turning the body with nobody at the controls.
  The scene gate alone does not cover a Mac window left visible behind another app:
  the scene stays `.active` there and the input stops all the same.
  So the hub also lets go when the app resigns active and drives nothing until it is in front again
  (`setAppActive(_:)`).
- **Captures never see a real controller.**
  `ControllerScreen` reads `.shared` only outside `reachyPreviewMode`,
  so a controller paired to the Mac running the suite cannot put the legend into a root reference;
  `Controller — game controller` hands in a hub naming one instead.
- **What no test can say is how it feels.**
  The rates are the sliders' half ranges per second and the deadzone is a guess,
  like every constant in the teleop path;
  the roll's direction follows the right-hand rule about the robot's forward axis and has not been checked on hardware.

## Headphones that track a head

`HeadphoneMotionMapping.swift`, `HeadphoneTeleop.swift` and `HeadTrackingSection.swift`,
plus a tracker per device: `HeadTracker.swift`, `HeadphoneTracker.swift` and, for visionOS,
`HeadsetTracker.swift`, `HeadsetAttitude.swift` and `HeadsetTrackingSpace.swift`.
AirPods or Beats that track the listener's head steer the robot's head,
and on visionOS the headset itself does,
from the Controller screen and from the pad over the camera.
It is a spike: everything here is tested except the signs and the feel, which need a device.

- **The device is a `HeadTracker`, and the hub is one for every device.**
  A tracker keeps a reference, turns its device's readings into attitudes relative to it,
  and hands each one to `HeadphoneTeleop.receive(_:at:)`.
  The hub decides the rest: when a reference is due (`takeReferenceRequest()`),
  the claims, the gate, the limiter, the silence watchdog and every way back to neutral.
  So the headset is a tracker and nothing more, and a followed head reaches the robot through one path.
  The tracker also brings its mapping, because the signs follow the frame its device reports in.
  `HeadphoneTeleop` keeps its name; on visionOS its "headphones" are the headset.
- **On visionOS the headset reads only while an immersive space is open.**
  ARKit gives no device pose to an app in the Shared Space (Apple's sample,
  "Placing entities using head and device transform", says so for `queryDeviceAnchor`).
  So `headsetTrackingSpace()` opens an empty, mixed `HeadsetTrackingSpace` while the hub is on,
  and the space switches the hub off when the reader closes it from the Digital Crown.
  The hub stays the one truth about on and off, so the tracker starts before the space has opened,
  and retries its session run until it does.
  While the space is open the system hides other apps' windows, and the footer says so.
  `queryDeviceAnchor` needs no authorization, so the tracker is never refused.
- **The headset's signs follow from ARKit's documented frame, not from a guess.**
  `HeadsetAttitude` decomposes the pose as a turn about the vertical, then a nod, then a tilt,
  and measures each against the reference angle by angle, because ARKit's frame knows where gravity is:
  a reference taken looking a little down then keeps a turn a pure turn.
  ARKit's roll is positive with the left ear down and the robot's with the right,
  so `HeadphoneMotionMapping.headset` is the measured reach with `rollSign` turned round.
  `HeadsetAttitudeTests` holds each sign against what the rotation does to the head's own axes,
  and goes red when `rollSign` is flipped back (checked by mutating it).

- **One pair of headphones, one owner, so the hub is shared** — `HeadphoneTeleop.shared`,
  in the game controller's shape (the section above).
  The first device run switched head tracking off on the way to the camera,
  because the Controller screen owned the hub, and the camera is where a followed head is worth the most.
  Surfaces claim it with `headphoneTeleop(_:priority:isActive:hub:)`:
  the Controller screen at `.screen`, `TeleopPadCluster` at `.overlay`,
  and the highest priority drives, the most recent among equals.
  On and off belong to the hub, so they survive a change of screen,
  and a hand-over keeps the reference, so the next surface starts from the same straight ahead.
  The surface that loses the head gets it back at neutral.
- **The pad over the picture has no robot session of its own**, so `ViewportView` publishes the gate it needs
  as `\.headTrackingMayDrive`: awake, and no power transition under way.
  Anywhere else it is false, and nothing claims the headphones.
  It also publishes the session itself as `\.teleopSession`, for the reasons in "Who holds the head" below.
  The pad carries a "Follow my head" button beside it,
  absent where the device cannot read headphones and after a refusal,
  because only the Controller screen's section can say why and open Settings.

- **A head is a pose, not a deflection.**
  `TeleopDriver.aim(_:)` sets the head's yaw, pitch and roll directly,
  so it skips the pad's mapping and its rotation zone: following a head never turns the body.
- **The reach is measured, and it is not the pad's.**
  The first device run gave every axis the pad's ±40°, and the head knocked against its stops.
  The pad never combines pitch with roll, because roll is a slider of its own; a head does.
  The daemon checks no collision by default (`check_collision` is false),
  and its analytical IK solves poses that put a Stewart motor past its URDF limit,
  for example 40° up with 35° of roll.
  `HeadphoneMotionMapping` therefore holds yaw ±40°, pitch 35° down and 30° up, roll ±30°,
  and pitch with roll inside a 35° cone.
  On a 2.5° grid over yaw ±40°, all 19 041 poses in that region solve
  and keep `stewart_1…6` inside their URDF limits.
  The script that measured it ran the daemon's own `AnalyticalKinematics` from `.venv-sim`,
  with `create_head_pose`, which is the same `from_euler("xyz", …)` that `ws/set_target` applies.
  Collisions are not part of that measurement, because nothing on the robot models them.
- **A followed head drives with a faster limiter.**
  The pad's `TargetSlewLimiter` (90°/s, τ 100 ms) put the robot about half a second behind a quick turn,
  while a head turns at 200–300°/s and arrives already smooth.
  `TargetSlewLimiter.headTracking` is 240°/s with τ 35 ms,
  `TeleopChannel.setLimiter(_:)` swaps it on the channel in flight,
  and `TeleopDriver` keeps the current one so a channel opened while following starts with it.
  Every reading asks for it and every release gives the pad's back,
  so the head returns to neutral at the gentler pace.
- **The section shows what the headphones report**, in Core Motion's own names and before the mapping,
  and which earbud the data comes from.
  The first device run had the nod and the turn reach nothing while the tilt worked,
  and Apple shows the headphones' axes only in a picture,
  so this line is how a device run tells which angle is which.
  Core Motion reads one earbud at a time and can switch to the other, a mirror image,
  so a change of `sensorLocation` takes a new reference.
- **Readings are relative to the first one.**
  Core Motion reports a headphone's attitude in a frame of its own,
  so the first reading after a switch-on, an attach or Recentre becomes the reference,
  and `CMAttitude.multiply(byInverseOf:)` gives every reading after it (`HeadphoneTracker`).
- **The signs are a device check.**
  `HeadphoneMotionMapping` assumes a right-handed frame with its vertical axis up.
  A wrong sign shows at once on the robot, and it is one number to flip.
- **It drives only while a thumb could, and never during a wake.**
  The Controller screen's controls, its game controller and its headphones all follow one gate,
  `TeleopOwnership.drivesFreely`: awake, no move and no power change, and no app holding the robot.
  A stream of targets just after the motors come on can take the daemon down (pollen-robotics/reachy_mini#1430).
- **Every way out puts the head back** — a lost claim, a switch-off, Recentre,
  and silence for `HeadphoneTeleop.staleAfter`, because an AirPod that leaves an ear stops the readings with no event.
  A head that was never followed is not put back: the pad may have a thumb on it.
  A pad goes out while a head drives its own target (`HeadphoneTeleop.drives(_:)`),
  because two writers on one target fight every frame.
- **iOS and visionOS, not macOS.**
  `CMHeadphoneMotionManager` exists on macOS 14 too,
  but nobody has checked by hand which Motion pane a refusal would open there,
  and a wrong pane has no runtime signal (`PrivacySettingsLink`).
  It does not exist on visionOS or tvOS at all, which is why Core Motion now lives in an iOS-only file.
- **No capture reads the device.**
  The section shows only for a status other than `.unsupported`,
  and only `observeDevice()` reads one — a call no capture makes.
  So adopting it moved no reference that predates it,
  four `Controller —` previews hand in the states they show,
  and `Camera — head tracking offered` and `— following a head` hand the pad a hub, off and on.
  `Controller — following a head` also hands in a reading, so its references show the live line.

## Who holds the head

`TeleopOwnership.swift` here, `RobotSession+Teleop.swift` and `RobotSession+TeleopParking.swift` in ReachyKit,
and `TeleopDriver.adopt` in ReachyTeleop.
A review against Pollen's app found four gaps, and each one is a rule now.

- **A surface starts from where the robot is, not from neutral.**
  Each pacer used to start at `TeleopTarget()`, so a head left turned by a move jumped to neutral at the first touch.
  `TeleopDriver.start(_:session:)` reads `RobotSession.currentPose()` once and adopts it:
  the target becomes the pose, and the channel takes it as its goal and as the pose it last sent,
  so the first tick sends nothing (`TeleopChannel.adopt`).
  The reading's head yaw is world yaw already, because the daemon measures the head from the base;
  the driver takes the head's own angle out as `yaw − bodyYaw`, as `init` does.
  A gesture that lands before the pose arrives wins, because the robot has already followed it.
  Nil keeps the old neutral start.
- **The LAN read is not `fullState()`.**
  The daemon stamps `/api/state/full` with microseconds, and the generated client's ISO 8601 transcoder refuses them,
  the trap `probeBackendReady` names.
  `RobotConnection.stateFrame()` decodes the same body through `JSONCodec.daemon` into `RobotStateFrame`.
- **A surface stands down while a move plays, a power change runs, or the robot parks** (`RobotSession.teleopHold`).
  The daemon ignores every target during a move, so a pad that moved would only pretend.
  The controls go inert under one line that says why, in the words the Moves strip and the power rows already use
  (`TeleopHold.caption`, in ReachyTeleop so the TV app shares it).
  When the gate opens again the surface reads the pose again (`TeleopDriver.readopt()`),
  because the move left the head somewhere else; a pose it cannot read falls back to the old reset to neutral.
- **Standing down also stops what is already moving** (`TeleopDriver.hold()`).
  A control disabled under a thumb cancels its drag with no end,
  so the knob stays off centre and the rotation ticker went on turning the body.
  A slider that jumped also leaves seconds of walk in the pacer.
  `hold()` stops the ticker, sets the channel's goal to the pose it last sent (`TeleopChannel.hold`),
  and drops a pose read in flight, so no reset goes out under a sleep.
  The Controller screen also ends a take that is recording,
  because the stand-down disables its Stop recording button.
- **The pad over the picture reads the session from the environment, not a flag.**
  It asks the session four questions: may it drive and why not, from where, who holds the robot,
  and whether to park on the way out.
  A `\.teleopMayDrive` flag beside it would be a second answer to the first question.
  With no session — a preview, or a host that publishes none — the pad drives as it always did.
- **Leaving parks the robot, once, when the last surface lets go** (`RobotSession.endTeleop`).
  Pollen's app parks the head when its controller closes.
  A visit opens at `start(_:session:)` and closes at `stop()`.
  The pad over the picture opens it while the pad is on screen, not while the picture is:
  a pad hidden under a camera that does not stream held its visit, and nothing parked.
  The robot parks only after the last visit closes and `teleopHandOverGrace` (1 s) passes with no new one,
  because pushing the Controller screen over the camera's pad ends one visit around the moment the next one begins,
  and SwiftUI does not promise the order.
  Only the visit that closed last may park, and a new connection forgets every visit,
  so an earlier grace does not park under a later visit or on another robot.
  A visit that drove marks the robot, so the screen that follows a pad still parks for what the pad did.
  Nothing parks while a power transition runs, an app holds the robot (the app and the daemon's idle reset own the head),
  the robot sleeps, a move holds the slot, or no visit moved the head.
  Each skip is a test in `RobotSessionTeleopParkingTests`, checked by deleting its guard.
- **A surface asks before it takes the robot from an app** (`Stop <app>?`).
  The Controller screen asks as it opens, and the pad over the picture at the first touch, which moves nothing.
  Confirm calls `RobotSession.takeRobotFromApp(named:)`, which waits until the daemon stops naming the app,
  and gives up a wake this session made for the app:
  without that, the parking after the stop puts the robot to sleep under the pad the reader asked to drive.
  It reads the daemon first and stops nothing when another app replaced the one the dialog named,
  because the daemon's stop names no app.
  A stop that fails keeps the wake's promise, because the app still runs.
  A failed stop's caption belongs to its own app, so a replacement app can still be asked about.
  Cancel leaves the surface inert with a caption naming the app, and it does not ask again for that app.
  The Controller screen keeps a Stop the app button under that caption, so a Cancel is not a dead end.
  The game controller and the headphones never take the robot from an app: only a touch asks.
  The dialog captures as nothing, so `TeleopOwnershipTests` holds its copy and its answers.
- **A daemon from 1.10 to 1.13 on the LAN puts the robot to sleep after a requested stop**
  (`daemonParksAfterRequestedStop`), so on those robots Confirm ends in a sleep the surfaces stand down for.
  From 1.14.0 a stop leaves the robot awake at zero.
- **Covered by references:** `Controller — a move is playing`, `Controller — app running`
  (the screen under the question and after a Cancel) and `Camera — pad standing down`.
  Not covered: the dialog itself, the re-read after a move, and the park, which are temporal.

## visionOS

`Apps/ReachyVision` runs this target's screens in a visionOS window.
`docs/research/visionos.md` says what was measured and what needs a headset.

- **visionOS takes the iOS branch where it has the API, and a fork of its own where it does not.**
  Every `#if os(…)` here used to be an iOS-or-macOS fork, so a third platform fell into the macOS branch,
  and that branch imports AppKit.
  The forks over UIKit and over iOS-only SwiftUI modifiers that visionOS also has —
  text input traits, inline titles, the web views, the clipboard, the Settings link, a notification's tap —
  now read `os(iOS) || os(visionOS)`.
  Alternate icons, quick actions, Live Activities and the call framing stay iOS only,
  because visionOS has none of them.
  A new `#if os(iOS)` owes the same question: does visionOS have this?
- **The viewport stays in the Live tab** (`FloatingViewportModel.offersSecondPlace`).
  The inspector column does not exist on visionOS,
  and a window floating over the app's own window is a second window, which visionOS gives the reader to place.
  The Live tab's options menu is absent there for the same reason.
- **The dock's bleed is zero**, because a headset has no cutout and no orientation.
- **No SFTP.** `RobotFileSystems.hasSSH` is false, so the Files row is absent
  and the Health screen settles in the state it takes for a robot with no LAN address.
  `ReachySSH/AGENTS.md` has why.
- **No capture covers visionOS.** The snapshot suite renders on an iPhone simulator,
  so nothing here certifies a visionOS layout. That is a simulator and headset check.

## Errors

**An error is shown by the screen whose action caused it.** A daemon failure goes into the slot on that screen's
model — `AppStoreModel.lastError`, `MovesModel.lastError`, `AudioSettingsModel.errorMessage`,
`SystemUpdateModel.state`, `WiFiSettingsModel.loadFailure`, `RobotHFLinkModel.linkError`. `RobotSession.robotError`
is **not** a fallback for anything: it holds the robot's connection and power, which are the only failures with no
screen of their own, and `RobotScreen` / `ConnectionScreen` are its only readers. It used to be `lastError` and
every funnel wrote to it, which is how an Apps failure — and before that a _cancelled_ Apps call — ended up printed
on the Robot tab.

- **Fill a slot with `lastError.recordDaemonFailure(error)`** (`DaemonFailure.swift`), never by describing the error
  here. Each of these models used to carry its own `describe` helper, and the moment the session stopped absorbing
  cancellations those eight copies would each have started printing the word "cancelled" on their own tab. The one
  filter is `RobotSession.message(for:)`; `recordDaemonFailure` is the one-liner over it, and it logs on the way past.
- Where the failure lands in a **state enum** rather than an optional (`SystemUpdateModel`, `AppInstallModel`), the
  same rule reads `guard let message = RobotSession.message(for: error) else { return }` — pulled into a private
  `fail(on:)` in both, because two of those guards in one function put `install` over SwiftLint's cyclomatic limit.
- `OnboardingModel` and `HFSignInModel` keep their own `describe`: they report BLE and `ASWebAuthenticationSession`
  failures, neither of which is a daemon call, and the latter already models cancellation as its own error type.
  `YourReachiesModel` maps relay failures to sentences of its own and so guards on `RobotSession.isCancellation`
  at the top of `report(_:)` instead.
- **A crashed app's `error` is a stderr _tail_, not a line, and only one surface may inline it.**
  `RobotAppStatus.error` opens with the daemon's own `Process exited with code 1` and carries the app's last stderr
  lines under it — uvicorn's logging interleaved with a Python traceback. `RunningAppCaption.label` therefore takes
  `Failure`: the dock passes `.inline` because its one caption line is the only place a crash can be read, and
  `AppDetailSheet` passes `.shownSeparately` because `failureRow` prints the whole tail two rows below. It used to
  inline there too, so "State" read `Process exited with code 1 / INFO: connection rejected (403 For…` — the first
  two lines of the very text underneath it, under a heading that promised a state.
  **The references passed over that for as long as it shipped**, because `RobotAppStatus.previewCrashed` was a
  single `ModuleNotFoundError` line, and a one-line tail renders identically whether a surface prints it once or
  twice. It is several lines now, on purpose; do not shorten it back.
- **An error rendered _in place of_ a state has to expire; one in a slot of its own does not.** `lastError` is
  cleared only by a later successful command, which is correct for `AppDetailSheet`, where it is its own red row
  under a state that stays visible. The dock has one caption line, so the same value there hides the state — and a
  refused Restart on an app that goes on running would hide it, and the conversation turn with it, for the rest of
  the session. `RunningAppModel.expireActionFailure(at:)` retires it after `actionFailureWindow`, driven by the poll
  rather than by a `Timer`: the poll is the only clock this model already owns, and while backgrounded there is
  nothing on screen for a stale refusal to be stale on. It must not be shortened to "clear on the next tick" —
  the tick can land milliseconds after the tap, which is the original bug (a refusal shown nowhere) wearing a
  stopwatch.
- **A revalidation nobody asked for may write to neither slot, and that is two rules, not one.** `AppStoreModel` and
  `MovesModel` are seeded in their initialisers from the catalogues `RobotSession.warmCatalogues` read off disk
  during the handshake, so the first frame after a cold start is rows rather than a spinner. Those rows are still
  owed a reading, and the fetch that pays the debt is `silent`: it may not **write** `lastError` — a red line under a
  perfectly usable menu is noise with nothing to act on, and it is the same category as a cancelled call — and it may
  not **clear** it either, or a background read would wipe the refusal from a Start or a Stop somebody is still
  reading. Only `refresh: true` reports, in both directions, because the user asked. A failed silent fetch leaves
  `catalogueIsWarmed` / `warmedDatasets` set, so the next visit tries again rather than settling for the cached list.
  - **Forcing `refresh` on that fetch is load-bearing, not defensive.** The session holds the same list in memory —
    it is what the model was seeded from — so `session.appCatalogue(refresh: false)` answers out of it and the robot
    is never asked at all. `MovesModel` needed a second edit for the same reason: its "already on screen, do not
    re-enter loading" early return swallows the warmed case unless `silent` is excluded from it.
  - **No reference covers any of this, and none can.** A warmed first frame renders pixel for pixel as the rows-on-
    screen state already captured; a silent revalidation draws neither a spinner nor an error; a failed one draws
    the rows without the error section, which is that same frame again. What is new is _when_ the frame appears,
    which is a temporal property. There is deliberately no "showing saved data" footnote of the kind the widget
    carries — the data is replaced within a second, and a badge that lives 800 ms is a flicker.
- **A verdict may only be reached from a reading that arrived.** `refresh` swallows its own failure with `try?`, so
  after an unreachable poll `session.runningApp` still holds the previous status — and timing _that_ as if it were
  fresh is what let a Wi-Fi blip during a stop be reported as a wedged daemon, with `WedgedAppNotice` sending the
  reader to restart the robot's software over Bluetooth. `noteTransition` now runs only on a successful read; a
  verdict already reached stands, and silence concludes nothing new. Anything else this model infers from elapsed
  time owes the same check.

## The store's scope and sort

`AppStoreFilters.swift` holds `AppStoreModel.Scope` and `.Sort`; `visibleApps` composes them as section →
scope → search → order. A file of its own because `AppStoreModel.swift` is within a few dozen lines of both
SwiftLint's file and type limits, and `--strict` turns that warning into a build failure.

- **`.recommended` is the default because the daemon's order _is_ the curation.** `list_all_available_apps`
  concatenates the curated `app-list.json` entries ahead of every other Space, and
  `hf_space._build_app_info` stamps **`source_kind = hf_space` on both lists** — so curation survives only as
  position in the array, and a default sort of anything else silently throws away the one editorial signal the
  store has. `keepsDaemonOrdering` in `AppStoreModelTests` predates the sort and is what said so.
- **Scopes are questions, not buckets.** `.community` is the complement of `.official`, so a private community
  Space answers both it and `.privateSpaces`. Partitioning them would hide such a Space from a reader who asked
  for community apps, which is the more surprising of the two ways to be wrong. And **official can only ever
  mean the author** — there is no verified flag on a Space, and the curated list is indistinguishable on the
  wire.
- **The two dates were already on the robot, undecoded.** `extra.createdAt` / `extra.lastModified`, folded onto
  that one spelling by the daemon's `_normalize_space_data`, and present in **both** its catalogue paths
  (checked against the live Hub API, not inferred). `JSONCodec.daemon` already reads ISO 8601 with fractional
  seconds and `Card`'s `value(_:_:)` already swallows a field of the wrong type, so decoding them cost two
  properties and no new parsing.
- **`sorted(by:)` is not stable**, so every sort ends in a tie-break on title and then `id`. Without it two apps
  by the same author swap places between redraws of a list nobody touched — invisible in a snapshot, which
  captures one frame.
- **A toolbar item moves every reference of its screen and none of any other.** The filter menu moved 8
  previews × 4 references and left the `App detail —` sheets alone, because the toolbar is on the screen and not
  on the sheet. Predict that count before recording; anything beyond it is a second finding.
  - **It renders at `maxDelta 13`, and that is not evidence it is missing.** The glyph is thin, light and on
    glass, which `ReachyDesign/AGENTS.md` records as rendering faint headless. A pixel-diff summary alone would
    read as "the bar resized"; cropping the reference and looking at it is what confirmed the button.
- **`record` overwrote a good reference with an unstable one, and the run after it caught that.**
  `Moves — dances loading` moved with the other 32 for no reason belonging to this change, and its
  freshly recorded copy then failed against itself while the copy at `HEAD` passed — an indeterminate
  `ProgressView` captured at an unlucky phase, the churn the previews section describes. So a re-record is not
  the end of the job: run `test:snapshots` again afterwards, and `git checkout HEAD --` anything that moved for
  a reason you cannot name.

## One page per app

**`AppDetailSheet` is the only page about an app, and both surfaces open it** — a store row and the dock's expand
button. It used to be two views: this one for a catalogue entry (install, update, remove, start-on-wake-up) and
`RunningAppSheet` for the process (state, restart, stop, settings). The split was real but it was about _models_,
not about apps: the store card needs `AppStoreModel` and `AppInstallModel`, which the root did not own. The reader
got one object with two half-pages, and a crashed app had no way back — the running half offered Dismiss and no
Start.

- **The two models live in `ReachyTabShell`, not in `AppStoreScreen`.** The dock is mounted on the `TabView` and
  expands from every tab, so a model built inside the Apps tab would be a second copy: install something from the
  dock's page and the store would go on offering "Install". `AppStoreScreen` adopts them into its own `@State`, the
  way `YourReachiesScreen` adopts the root's.
- **Which sections appear is decided by the app's state, never by which surface asked.** `runningStatus` is read off
  the session and matched against this app by name (`matches(installed:)` covers a Space slug that differs from its
  Python entry point) — not through `model.isRunning(_:)`, which needs the installed list the dock's page may not
  have loaded yet. `loadInstalledIfNeeded` fills that in without the catalogue's Hugging Face round trip.
- **Start is gated on `isBusy`, not on "has a status".** A crashed app keeps its status so its output stays
  readable; hiding Start for it is what left the merged page with no way to try again, and the reference caught it.
- The toolbar button reads "Minimize" while the app holds the robot and "Done" otherwise. Closing the page never
  stops anything — only Stop does.
- **Start depends on the robot's power now, and the two power conditions are shown differently on purpose.** A
  sleeping robot keeps its Start — `RobotSession.startApp` wakes it — and only the footer says so, because a Wake up
  button beside a button that wakes is a step the reader does not have to take. A _stopped backend_ gets
  `AsleepBanner` instead and Start goes out, because the way back is a 90 s job and that is a decision, not something
  to meet inside a tap. Both follow `MaintenanceCard`'s rule: a disabled control with no reason attached tells the
  reader nothing to act on. `PowerTransitionRow` covers the seconds in between; it is shared with `RobotScreen`
  rather than copied, and it is what keeps Start from reading as a button that did nothing.
  **The three states are captured** (`App detail — robot asleep`, `— robot backend stopped`, `— waking up to
  start`), and they had to be pointed at `RobotApp.previewConversation`: `previewCatalogue[0]` and
  `previewInstalled[0]` carry different `spaceID`s, so `matches(installed:)` never joins them.
  `App detail — installed` was a picture of the _not_ installed state for that reason until #119
  gave it an installed list of its own (`.preview(name: "reachy-mini-dance", installed: true)`),
  which is the pattern to copy: seed an app that is installed in its own right,
  because fixing the shared fixture would move references belonging to other screens.

- **The header's button sits under the name, never beside it.**
  Beside it, `AppIdentityHeader`'s text column kept about 110 pt on a phone,
  and the badges were wrapped a letter to a line ("Of / fi- / ci / al", "2 / 1 / 4").
  Every iPhone reference with an Install or Start recorded it, and passed —
  a reference that passes is not one anybody reads.
  `ViewThatFits` choosing between beside and under was tried first and is not enough:
  by ideal sizes the row fitted with a couple of points to spare, the laid-out column still got less,
  and the badges came out as "…".
  The row is top-aligned under a button and centred without one,
  which kept the 13 previews without a button byte-identical and moved the 9 with one.
  The badges themselves still fall back to one per line rather than a letter per line
  at text sizes where even the full column is too narrow.
  **Each badge sets its glyph against its word itself (`.reachyInline`, in `ReachyDesign`).**
  Left to the `Form` row, a `Label` puts its icon in a column of its own,
  so the seal stood 21 pt from "Official" and the heart 14 pt after it, with its own 214 22 pt away —
  the heart read as part of "Official". Measured off the reference by ink columns, not by eye;
  now 6 pt inside a badge and 15 pt between two.
  **The header's Install or Start button takes the same style, and so does the Robot tab's Link row** —
  every `Label` that is part of a row rather than the row's own label.
  The button's glyph stood 18.5 pt from its word, the Link row's check 18 pt from "Connected",
  and that row's separator started under "Connected" instead of at the row's inset,
  which is why the row also pins `listRowSeparatorLeading` to its own leading edge.

- **The install log is a console embedded in the page, and there it offers no search** (`LogConsoleView.isEmbedded`).
  SwiftUI hoists `.searchable` to the bar of the page around the console,
  and on an iPhone that put "Filter log" over the page's last row, "Hide this author's apps".
  The console's toolbar items still reach the page's bar; only the search field is withheld.

- **Over the relay the store is Discover alone, and the page knows less (#158).**
  `AppStoreModel+Relay.swift` holds the fork, keyed on `isOverRelay` (`session.canInstallFromCatalogue`),
  so every preview built on a client without that capability renders exactly as before.
  Nothing lists what a relayed robot has installed, so `sections` drops Installed rather than fill it with
  this visit's installs, and `relayTwin(of:)` stands in for the list with the two things that are known:
  the app the robot says is running — whose name is the entry point to start it by —
  and an install this visit confirmed, started by its slug, the name the daemon itself assumes.
  Install waits for one answer with no log, so `AppInstallModel.streamsLog` swaps the console for a sentence,
  and a silence reads as unconfirmed rather than failed, because asking again is free.
  Update, Start on wake-up and Remove are HTTP;
  the page says so in the footer of the section they would fill (`actionsFooter`),
  and Restart is gone from the page and the dock because the relay has no verb for it.
  The note was a row of that section once, and with the three controls gone
  it was a lone grey sentence in an empty card.
- **From daemon 1.13.0 the relay's store is the LAN's, minus the startup app.**
  `isOverRelay` still means any relay, because the catalogue is still this device's reading of the Hub,
  and the store's failures are worded by it.
  `listsInstalled` is the new question: the LAN, and a relay with `RobotSession.hasRelayAppStore`.
  It brings back the Installed section, Update and Remove on the page and Restart on the page and the dock,
  and it retires `relayTwin`, because a robot that lists its apps needs no guess.
  Start on wake-up stays behind `!isOverRelay`, and the footer says the robot's own network is where it is.
  The relay has no update summary, so `checkUpdateOverRelay` asks `apps.check_update` for the app on screen,
  and a row shows an update badge only after its page was opened.
  The relay's refusals are said by `AppStoreRefusalCaption` (`recordAppStoreFailure`),
  with an unknown reason left in the daemon's words.
  The six `… over the relay on 1.13` previews park a 1.13.0 status on the session;
  the older relay previews park none, so they keep the 1.10 store and did not move.

## Report, hide and the notice (App Review 1.2)

`AppModeration`, `AppModerationActions`, `CommunityAppsNotice`, `HiddenAuthorsScreen`,
and `AppModerationStore` / `HubSpacePage` in ReachyKit.
ADR 0006's decision 4 says the Python store owes guideline 1.2's three things as much as the web apps do,
because Discover lists strangers' Spaces too;
this is that half, and it ships.

- **Discover is moderated and Installed is not.**
  Hiding an author takes their cards out of Discover and nothing else:
  Installed is what is on the robot, and hiding there would leave an app with no page left to stop or remove it from.
  So `canHideAuthor(of:)` answers false for an installed row even when it names an author —
  `installedWithAuthorNoHide` is there because the fixture's installed app has no card,
  and the guard could be deleted with every other test still green (checked by mutating it).
  **A card with an installed twin offers no hide either** (`AppStoreModel.canHideAuthor(of:)`),
  and the relay is why: it has no Installed section, so the card of the app that runs or was just installed
  is the only page that can start it. `installedTwinOffersNoHide` holds it.
  On the LAN the same rule takes Hide off `App detail — installed`, whose card joins an installed row.
  Report is offered on every page with a Space id: it is the Hub's own form,
  and an app worth reporting does not stop being one once installed.
- **The sign-in gate sends no token anywhere.**
  It opens when the robot's own account reads as signed out, and its button opens the account sheet.
  Linking is a step somebody takes there (ADR 0003, amended 2026-10-16):
  the store used to put this app's token on any robot that read as signed out, unasked.
  The screen follows `RobotSession.knownRobotHFAccount`, because the sheet links the robot over a screen
  whose `.task` does not run again; the reload that follows forces a fresh catalogue.
- **The notice is not part of `visibleApps`, and the sign-in gate is.**
  Folding it in would make every store test agree to a notice first.
  The screen draws no rows while `showsCommunityNotice` is true —
  a row under an overlay is a stranger's app shown before the agreement the overlay asks for —
  and suppresses the loading label, which would otherwise draw under the notice on a first visit.
- **Hide asks nothing and leaves the page.**
  The way back is the row Discover adds while it is hiding anything,
  and the filter menu whenever anybody is hidden; both open `HiddenAuthorsScreen`.
  An empty Discover whose every card is hidden says so (`AppStoreEmptyState`)
  rather than blaming the robot's search.
- **The notice is versioned, not a flag** (`AppModerationStore.Notice`).
  Add a version when it comes to say something materially new, and every reader sees it again.
  The web apps' notice is version 2, and it says everything Discover's version 1 says,
  so the store keeps one number and an agreement to 2 covers Discover;
  agreeing to 1 afterwards never lowers it.
  Discover still asks for 1, so a shipped build, which lists no web apps, asks nobody again (ADR 0006, decision 4).
  `AppModeration.preview()` agrees to every version, so no list in a preview shows a notice unless it asks for one.
- **Previews never read the reader's choices.**
  `AppStoreModel.preview` takes `AppModeration.preview()`, accepted and hiding nobody,
  so no reference taken before the notice existed came out as the notice,
  and somebody who hid an author on the simulator the suite runs on cannot move a reference.
  The notice, an author hidden, every card hidden and the list in both its states are captured;
  the row's context menu is not, and cannot be.
  Adopting it moved exactly what was predicted — the 21 previews of the app's page, 84 references,
  for two rows and a footer under View on Hugging Face — and no store list and no root capture.
  `App detail — waking up to start` carries `PowerTransitionRow`'s spinner,
  so it was recorded in a full run: recorded in a run of four classes it failed the next full one
  on a 20 × 20 px square, the spinner's phase and nothing else.
- `AppStoreModel+Rows.swift` and `AppStoreEmptyState.swift` are moves, not features:
  `AppStoreModel.swift` and `AppStoreScreen.swift` were at SwiftLint's file and type limits,
  and `--strict` fails the build on either.

## An app's own settings

`AppSettingsScreen` is **the only `WKWebView` in this app**, and the only screen that is not built out of the design
system — because there is nothing to build it out of. The daemon carries no route for an app's configuration; it
reports a port (`extra["custom_app_url"]`) and the app serves its own page there. A native screen could only be
written against Conversation App 1.0's `/rpc` and would leave every other app with no settings whatsoever.
(`WebAuthenticationBrowser` is **not** a second web view — that is `ASWebAuthenticationSession`, out of process on
purpose so no Hugging Face credential passes through one of ours.)

- **The page stays on its own origin.**
  `AppSettingsNavigation` lets the main frame go only to the page's scheme, host and port.
  Any other `http` or `https` link opens in the system browser, and anything else is refused.
  The sheet has no address bar, so a page that left its origin would put another site under a "Settings" title.
  Subframes stay the page's own business, as in the JS app host.
- **Over the relay the robot has to be found on this device's network first** (`RelayedAppSettingsScreen`).
  The relay does not carry the page.
  Daemon 1.16.0 names the page with the robot's Wi-Fi address (`custom_app_lan_url`),
  and `reachy-mini.local` serves the daemons before it.
  Neither proves which robot is there, so `RobotSession.relayedAppPage` asks the daemon at each address for its hardware id,
  and only this robot's own opens the page (rule 4).
  It asks only a `.local` name and a private address, because the daemon passes any other host through as it is.
  The search starts when the screen opens, which is after a tap:
  the first request to a local address can make iOS ask for the Local Network permission.
- **A page bound to loopback is not offered on either link**, because it answers the robot alone.
  The path and the query that the app declared are kept.
- **`AppSettingsSection` decides whether to offer it, not the screen.** `RobotSession.appSettingsURL(for:)` answers nil
  without a declared port and without a LAN address; the row adds `state == .running` and `isReachable`, because
  the process serving the page is the process that crashes. There is no way to reach an app's settings while it is
  down, which is worst precisely when a bad setting is what took it down — say so rather than papering over it.
- **The row was invisible on every real robot for as long as it shipped, and not because of any of that.** The
  daemon builds a running-app status as `AppInfo(name=…, source_kind=INSTALLED)` with an empty `extra`, so
  `customAppPort` was nil for the one app anybody wanted it for. `RobotSession.describedFromInstalled` is the join
  that fixes it; the previews never caught it because their fixtures carry the metadata a real status does not.
  When something on this page is missing on hardware and present in a reference, suspect the status rather than the
  view.
- **`.ready` has no reference and cannot have one.** The web view renders nothing headless and is not even mounted
  under `reachyPreviewMode`, and unlike `CameraViewport.streaming` this phase grows no chrome to capture over it —
  so it is uncapturable in the sense `SceneViewport.ready` is. `.loading` and `.failed` are both covered.
- The Settings row's presence and absence are both already under cover, and by accident of the fixtures rather than
  by design: `previewConversation` declares 7860 so `Running app — conversation` shows the row, and
  `previewInstalled[0]` declares nothing so `Running app — running` shows the page without it. Keep it that way —
  a reference for the offered state alone cannot tell a conditional row from a permanent one. `previewInstalled[0]`
  carrying no metadata at all is not an oversight either: it is what a local app with no Hub card looks like, which
  is the one case `describedFromInstalled` still cannot describe.

## The robot check

`RobotCheck/` — motors, camera, microphones, sound, and a report for support.
`RobotCheckPlan` in `ReachyKit` decides, `RobotCheckModel` runs the motions,
and `RootRobotCheck` holds the model and presents the sheet (`ReachyRouter.showsRobotCheck`).
Help & support opens it, and so does `MotorFaultRows` on the Robot tab and on State.

- **Change the sequence in the plan and run `RobotCheckWalkTests`.**
  The walk holds one motion at a time, no wake and no probe after a cancel,
  a robot that ends as it was or a report that says no, and no late answer.
- **A motion is a task of the model and not of a view**, so the way back runs when the sheet or the shell goes away.
  The model compares `RobotSession.robotCheckConnection`: another robot gets no motion from an old check.
- **The check stops nobody.**
  A robot that an app, a dance or another device holds makes the step "not checked".
  The owner can stop the app with a button that follows its name (`TeleopOwnership`).
- **Nothing measured is never a pass**, and an owner who saw a movement does not change that.
  `MotorProbe.tolerance` is not calibrated on a real robot, and the report says so.
- **The report is a log in English**, as the connection journal is.
  A new free text goes through the redaction in `RobotCheckReport`, and `RobotCheckReportTests` must carry it.
- `RobotSenses` and `RobotCheckSections` are what the first run and the check share.
  A change there moves the references of both.
- `RobotCheckLiveTests` runs the motor step against `mise run sim-daemon` (`REACHY_SIM_HOST`, `REACHY_SIM_PORT`).

## The first run (#169)

`FirstRun/` — `FirstRunFlow`, `FirstRunModel` and one view per step:
welcome, name, motors, camera, microphone, speaker, done.
`RobotSession.offersFirstRun` decides whether it is drawn, and `ReachyKit/AGENTS.md` says when that is read and written.

- **In place of the shell, not over it.**
  The root's fork draws the flow where `ReachyTabShell` would be,
  for two reasons that each rule out a cover:
  Pollen's apps keep the robot asleep until their wizard has run and every Wake up button lives in the shell,
  and the shell's viewport would mount a `RealityView` beside the flow's twin.
  Nothing else in the root changes — the sheets, the lifecycle and the call stay above both.
  `RobotCommands` and the Home Screen's quick actions can still wake the robot underneath;
  that is somebody choosing to, not the app doing it for them.
- **Finishing and skipping are one call**, `RobotSession.finishFirstRun()`,
  and it is what swaps the flow for the shell.
  So **Skip setup** is in the toolbar of every step but the last, and nothing in the flow navigates anywhere itself.
- **On the LAN the root opens the robot's own data channel, and holds it only while it is owed.**
  `FirstRunLANLink` is the closure `RobotSession.firstRunServices.openLANChannel` calls during a connect:
  a `RemoteRobotLink(address:)` on the robot's `:8443` signaling, started, and handed back once its data channel
  opens — or dropped after eight seconds, which is what the connect gate waits at most.
  When the robot turns out to be new, the same link is the camera step's picture and the channel the end writes to.
  `RootFirstRunLink` closes it as soon as nothing holds it: a connect no longer reading, and no run on screen.
  The end of the run holds it too (`RobotSession.isWritingFirstRunFlag`):
  the offer goes before the write, and closing on the offer alone cut the channel under the write.
  The opener is set in `ReachyRootView.init` on the session built beside it, so `@State` keeps the pair together;
  previews never connect, so they never open anything.
- **On the LAN the pose comes off the daemon's socket; over the relay it is polled.**
  `FirstRunStateReader` answers one frame per ask from `RobotStateStream`, five a second with the head motors, the
  antennas and the voice — joined, because the socket's own frame decodes no `doa`
  (`StateStreamUpdate.hearing` reads the generated half). It never answers the same frame twice:
  a socket gone quiet reads as a failed frame, which is what the checks count before they give up.
- **The twin is the flow's own `RobotSceneModel`, built on first use** — over the LAN socket, or over a polled
  `RemoteStateStream` on the relay.
  Not the viewport's:
  the `pose` channel hands its frames to one reader, and the viewport claims it once the shell appears,
  so a second `RemotePoseStream` here would be competing for it.
  Built lazily by `FirstRunModel.startTwin()` because the root re-runs `FirstRunFlow.init` on every phase change,
  and a scene model carries a RealityKit lighting rig.
  Over the relay it is polled at five frames a second, beside the sleep-position check's own four:
  `RemoteControlChannel` queues per command name, so the two polls wait behind each other and never in front of a wake-up.
- **Two checks read the robot; the rest are a person's judgement**, as in Pollen's wizard.
  The sleep-position check holds Wake up until `SleepPosition` passes, and fails open where the robot cannot answer —
  no `head_joint_positions` on a 1.9.x snapshot, or three failed reads before any arrived.
  The microphone check is the robot's own array reporting `speech_detected` twice in a row,
  not a meter on this device's copy of the audio — this app has none,
  and the question is whether the _robot_ hears.
  `doa: null` four frames running reads as unsupported, which is firmware below 2.1.0 as often as no array.
- **The speaker step shares `AudioSettingsModel` with Settings**, so the rule that the slider writes only when a gesture ends lives in one place,
  and its test sound now plays over the relay as well (`RemoteRobotConnection+TestSound.swift`).
- **The steps reuse `OnboardingStepScaffold`** rather than a copy — the same heading, form and pinned actions.
  The name step reuses the onboarding's copy and `RobotNameField`'s footer word for word.
  The scaffold holds its form and its footer to `Metrics.readableForm`, centred,
  because in place of the shell the run has the whole display:
  on an iPad the steps drew ~1180 pt buttons and one-line paragraphs.
- **What the references can and cannot hold.**
  Every step and every state a reader can land in has a `First run —` preview,
  plus `Root — first run over the relay` for the fork itself.
  The twin is a `RealityView` and the camera a Metal layer, so both capture blank:
  those references cover the words, the checklist and the buttons around them,
  and `FirstRunModelTests` covers the gate, the listening and the name.
  Whether a limp head really settles inside the bands on every unit is a hardware question no test here can answer.

## Hosted JS apps — the #159 prototype

`JSApps/`, compiled in `DEBUG` only and reached from Settings → Advanced → Web apps.
`docs/adr/0006-js-apps.md` holds the decisions; what follows is what the code relies on.

- **The page is the web view's own document, not an iframe in a page of ours.**
  The SDK sees `window.parent === window`, boots from the URL fragment without `host:init`,
  and posts its protocol to its own window,
  where `JSAppHostBridge`'s document-start script forwards `embed:*` to Swift.
  `JSAppHostLiveTests` proves that against a real Space when `REACHY_JS_APP_LIVE` is set,
  on macOS through `swift test` and on an iOS simulator through `xcodebuild test` (its doc comment has the line).
- **Under the page, the gate is live — and over the LAN it reconnects.**
  Releasing the relay session drops the root back to `ConnectionScreen`,
  whose `CandidateSweep` starts on appear and dials known and Bonjour addresses with `automatically: true`.
  A robot on the same Wi-Fi is therefore connected again over the LAN while the page holds it,
  and the daemon admits that: its `robot_app_lock` gates central sessions and local Python apps,
  never a LAN client.
  The prototype leaves this in place, since it is a measurement;
  the shipping phase that keeps the shell up while the robot is lent must also keep the sweep from dialling.
- **The hand-over keys on hardware id, so a simulated daemon cannot be lent.**
  The daemon derives that id from the Pollen audio board's USB serial and omits it without one,
  so `mise run sim-daemon` registers on central (it does, given a Hugging Face token on the Mac)
  but is listed without an id: `JSAppsPrototypeModel` reports it as not listed,
  and `RootJSAppHost.open` releases nothing.
  Matching it by name or peer id instead would break project rule 4 for a robot that does not exist.
- **`RootJSAppHost` is mounted on the root, above the gate**, for the reason `RootSheets` is:
  over the relay this app's session is ended before the page loads,
  the phase leaves `.connected`, and the shell — with the screen the app was opened from — is thrown away.
- **Only the page's own document speaks for the app.** The injected script forwards a message only when
  `event.source` is the window itself and `event.origin` is its own, and the handler drops any script message
  that is not from the main frame at the Space's host (`JSAppHostBridge.admits`):
  `window.webkit.messageHandlers` is there in every frame, and a frame the page embeds is somebody else's code.
  `JSAppHostBridgeTests` runs the script in a bare `JSContext`, so it needs no WebKit.
- **Opening is guarded by a flag of its own** (`RootJSAppHost.isOpening`), because over the relay
  `freeRobot` can take twenty seconds with `hosted` still nil, and a second tap would open the app twice.
- **Closing waits for `embed:left`**, because that is the page putting the robot to sleep;
  `JSAppHostModel.leave()` gives it 9.5 s, the reference host's bound.
- **The token is the narrow one** (`HFOAuthConfiguration.reachyMiniWebApps`), in memory,
  and the web view's data store is non-persistent, so the page's own copy dies with it.
- **A Python app that holds the robot is stopped first, and only if the reader agrees.**
  Central admits the page beside a running app as a control-only session,
  so the two would send the motors commands at the same time.
  `JSAppOpenPlan` decides from `RobotSession.appForHandover()`, a reading taken at the tap,
  because the dock's poll is up to 15 s old while idle.
  `RootJSAppHost` asks with a `confirmationDialog`
  — `Stop <app> and open` or Cancel — and waits through `RobotSession.stopRunningAppAndWait(stopping:)`
  before it hands the relay over.
  Confirm names the app it stops, and an app that replaced it is asked about again.
  The page also waits for the parking that follows the app, so it does not drive the robot under a sleep or a return to zero.
  An app already stopping is waited for with no question; a refused stop or a wait that runs out
  keeps the page shut, with an alert.
  The dialog and the alert capture as nothing, so `JSAppOpenPrompt` holds the words and `JSAppOpenPlanTests` reads them.
- **The list carries guideline 1.2's three things, and they are the Python store's.**
  `CommunityAppsNotice(notice: .webApps)` stands in front of the whole screen, the sign-in included;
  `JSAppsPrototypeModel.visibleApps` is empty until the agreement, so no row can reach the screen before it.
  Each row's context menu holds `AppModerationActions(app:moderation:)`, Report and Hide,
  and `HiddenAuthorsScreen` is the way back, with a footer that names both lists.
  The hidden authors are one list for both catalogues (`JSAppModeration.swift`).
  A web app is never installed, so Hide is offered for every app with an author.
- **Every state around the page is previewed, and `.live` is not.**
  `JSAppHostPreviews` captures loading, the three steps of connecting and a connect with no step,
  the leave and a failed app, each from `JSAppHostModel.preview(_:)`;
  `JSAppsPrototypePreviews` captures the list's notice, signed out, a failed sign-in, central being asked,
  the listing, a robot held by an app, a robot not listed, central failing, the catalogue loading and failing,
  an author hidden and the hidden authors' list, each from `JSAppsPrototypeModel.preview(…)`.
  Both files sit inside `#if DEBUG`, like the code they show; the snapshot target and the storybook build Debug.
  `.live` is the page alone, and a web view renders nothing headless, so it is uncapturable
  in the sense `AppSettingsScreen.ready` is.
  `.left` lasts until the cover goes.
  Not captured either: the sign-in sheet, which is `ASWebAuthenticationSession`'s, the row's context menu,
  and the dialog and alert above.
  Every host phase but the failure carries a spinner, which captures at whatever phase it reached.

## Maintenance, and the guard the robot does not have

`MaintenanceCard` carries the two `/cache/*` actions. Both delete something on the robot, both are irreversible from
here, and both sit behind a `confirmationDialog` — but only one of them needs a rule:

- **`reset-apps` is `shutil.rmtree("/venvs/apps_venv/")` and nothing else.** The daemon does not stop the running app
  first, so its interpreter is deleted underneath it. `MaintenanceModel.blockingApp(_:)` refuses while
  `runningApp.isBusy`, and the card **names the app to stop** rather than only greying the button out — a disabled
  control with no reason attached tells the reader nothing to act on. An unfamiliar process state counts as busy,
  the way `RobotAppStatus.State.isBusy` treats it: refusing to delete an environment that might be in use is the
  safe way to be wrong.
- The description goes **above** the button in both rows, which is how the robot's own dashboard reads it and the
  right way round for something irreversible: what it does before the thing that does it.
- **The dialog's keys deliberately do not echo the buttons'.** `Uninstall all apps` and `Uninstall all apps?` differ
  only in punctuation, and the catalogue derives one Swift symbol per key — that pair is a hard `xcstringstool`
  build error, not a warning. Hence `Remove every app?` and `Clear cached models?`.
- `canPerformMaintenance` gates the whole section, so a Lite robot and a relay session show nothing — the same shape
  as `canConfigureWiFi`. **The gate is only under cover because `PreviewRobotClient` conforms to
  `CacheMaintenanceClient`**, which is why that conformance exists: the gate asks "does this client speak that
  protocol", so without it the section is absent from every `Settings —` reference and `Settings — Lite robot`
  certifies nothing at all. `WiFiConfigClient`, `TeleopClient` and `DaemonLogClient` are on the preview client for
  exactly this reason; a new capability gate needs the same line adding or its screen quietly loses coverage.
  Which reference shows it is decided by scroll position, not by the gate: **`Settings — backend stopped` is the one**,
  because a stopped backend drops the audio section and pulls Maintenance up into the frame. `Settings — wireless
  robot` and `Settings — rename unavailable` pass the gate too and keep the section below the fold, so they did not
  move when it was added — which is the tell, not a bug. Content lives in the five standalone `Maintenance —`
  references.

`WiFiSettingsCard` gained "Forget all" on the same principle: one `/wifi/forget_all` rather than a loop over the
rows, because the per-network route answers 409 while another `nmcli` operation runs and a loop would race itself.
It appears only above one saved network — `Wi-Fi — own hotspot` (one) captures its absence, `Wi-Fi — on a network`
(three) and `Wi-Fi — join failed` (two) its presence. The count is over `known` as the daemon sends it, `Hotspot`
included, so a robot with one real network saved offers the button as well; that matches the rows, which list every
entry the same way and let the robot answer 400 for its own hotspot.

## The robot's state screen

`Health/` — a screen pushed from the Robot tab, fed by two sources that fail independently and are never presented
as one. The **two sections are named after their sources** (`Control loop`, `System`) rather than merged, because
where a number comes from decides whether to trust it when the other half is missing.

- **A screen and not a section on the tab, and the lifecycle is what earns that.** As a section it held an SSH
  connection open for as long as the app was connected to the robot, and carried a password sheet and a failure row
  inline on the tab the app opens on. The reading now starts on `.task` and stops on `.onDisappear`.
- **The daemon's half is free and works everywhere.** `control_loop_stats` rides the status `RobotSession` already
  polls every three seconds. `RobotScreen` — not the screen — records it through `.onChange(of:initial:)`, so the
  series is already a line when the screen opens instead of taking three minutes to become one, and a second timer
  over a three-second poll would sample the same value twice as often as it changes.
- **The operating system's half is SSH, and it is LAN-only by construction.** `session.address == nil` builds the
  model with no file system at all, which settles it in `.unavailable` — the same gate `filesLink` uses, and the
  reason is the same (ADR 0003: the relay carries WebRTC, not a tunnel). The footer says so instead of offering a
  sign-in that could not connect. The **link** on the Robot tab is hidden only when _both_ halves are gone.
- **It never prompts.** An absent credential settles in `.needsPassword` and waits for a row to be tapped. A health
  panel that raises a password field on open has turned a passive reading into a demand.
- **Sampling is gated on `scenePhase == .active`** as well, the same gate `RunningAppDock` puts on its poll.
  `stop()` keeps `phase` at `.sampling` on purpose, so the readings stay on screen through the gap and `start()`
  reconnects on the way back; a panel that blanks itself whenever the app is put away is a panel nobody trusts.
- **`HealthFormat` exists because two screens spell the same number.** The Robot tab shows the loop rate beside the
  link and the screen shows it again at the top; two formatters is two answers to "how fast is the loop" that can
  disagree by a decimal place.
- **`SSHPasswordForm` takes bindings, not a model**, because two screens now sign in to the same robot. Typing it to
  either model would mean a second copy of the field, the footer and the shipping-default password warning — and the
  warning is the part that must not be allowed to drift. `HostKeyConfirmation` was already model-free.
  - **Its `error` slot is not optional decoration, and both models owe it a `lastError`.** A refused password is the
    one failure that does not land in a phase anybody can read: it goes back to `.needsPassword`, which is a row
    offering the sheet again, while the sheet stays up over it with the field cleared underneath. Passing `nil`
    there — as this screen did first — makes the entire answer to a mistyped password a text field emptying itself.
    The key is shared with `RobotFilesModel`, so the two paths say the same sentence.
- **The sparklines are Swift Charts**, which ships with the OS well below this app's floor. Their y-domains are
  **fixed** (`HealthMetric`), never fitted to the data: a sparkline that scales to its own extremes turns a 0.3%
  wobble in memory into a mountain range and a processor pinned at 100% into a flat line. Each is
  `accessibilityHidden` — the row above states the value in words, and voicing sixty points is that fact sixty times.
- **The thresholds are hardware facts and live in `HealthLevel`, tested.** 80 °C is where the Raspberry Pi 5 begins
  soft-throttling, so `elevated` arrives before it rather than after. No reference image can tell a wrong threshold
  from a right one, which is why they are not inline in the view.
- **A preview injects fixed series.** Live samples would redraw differently on every capture. `RobotHealthModel.preview`
  fills the daemon's series always and the other three only while `.sampling`, which is exactly what the screen shows
  when SSH drops: the loop keeps drawing and the operating system's rows go.

## Files on the robot

- **An upload asks before it replaces a file** (`RobotFilesModel.add(from:)`).
  A picked file with a name that the folder already has used to go over the robot's copy with no word.
  The folder is read again for the question, because an app on the robot writes files too,
  and a folder that cannot be read gets no upload.
  A folder with that name is refused.
  Replace on a row asks nothing more: the reader has named the file already.
- The dialog captures as nothing, so `RobotFilesModelTests` holds the question and the write that waits for it.
- What `write` does on the robot is in `Sources/ReachySSH/AGENTS.md`.

## Strings

Project rule 9 in the root `AGENTS.md` is the whole of it: `.reachy("…")` where SwiftUI takes a
`LocalizedStringResource`, `String(localized: .reachy("…"))` where the value has to stay a `String`. Two things this
target learned doing it:

- **A caption type, not `String(describing:)`.** `DaemonStateCaption` maps the generated
  `Components.Schemas.DaemonState` onto words; `RunningAppCaption` does the same for a process state. Both live here
  rather than in `ReachyKit`, because `ReachyKit` does not link `ReachyDesign` and must not start — a caller maps its
  own domain type onto a presentation value, never the reverse.
- **A sentence is one key.** Prose split across `+` for the sake of the 120-column rule became one literal with
  `// swiftlint:disable:next line_length` above it. Two half-keys cannot be reordered by a translator, and the
  fragments collide as generated symbols with whatever else ends in the same words.
- **A caption may be shared by two surfaces, and then it takes an argument rather than a screen.**
  `SystemUpdateCaption` maps `SystemUpdateModel.State` for both `SystemUpdateCard` and `DaemonUpdateScreen`; four of
  its nine arms were already word-for-word identical, which is rule 10's trigger and the hazard `RunningAppCaption`
  names — two surfaces that must not be allowed to say the same fact two ways. What genuinely differs is not the
  screen but the **question**: in settings an update is an offer, so up to date is the good news; in front of a
  daemon below this app's floor it is a requirement, and up to date is the dead end. Hence `Purpose`, the same shape
  as `RunningAppCaption.Failure`. It returns a three-case `Row` rather than a view, which is what keeps the file
  reachable from `swift test` — and what took two nine-arm `@ViewBuilder` switches, one of them the expression
  `docs/research/ios-27.md` recorded as unable to type-check in reasonable time, down to one three-arm renderer.
  Nine arms is cyclomatic complexity 10, exactly what `--strict` allows, so every fork on `Purpose` is a function of
  its own; one `if` or `??` in `row(for:purpose:installed:)` would fail the build.

## Previews and snapshots

`Previews/` sits here but is **excluded from the SwiftPM target** (`Package.swift`) and compiled only by the Xcode
targets in `Apps/`. `#Preview` is an external macro implemented by `libPreviewsMacros.dylib`, which ships inside
Xcode's platform SDKs and not in the pinned swift.org toolchain — a `#Preview` anywhere under a SwiftPM target breaks
`mise run build`, `mise run test` and CI with "plugin for module 'PreviewsMacros' not found".

Adding a screen (project rule 8) means: a preview per state in `Previews/<Screen>Previews.swift`, whatever seam and
`#if DEBUG` factory those states need, `mise run test:snapshots:record`, and `git add` on the PNGs.

- Preview files use `@testable import ReachyUI`; that is why `ENABLE_TESTABILITY` is set for the whole Xcode project.
- **Prefire reads previews off the filesystem; Xcode compiles the file list Tuist baked in.** A new file under
  `Previews/` is therefore picked up by the generator but not compiled until `mise run project` runs again — which is
  why the snapshot tasks depend on it. A bare `xcodebuild` skips that and fails with "cannot find … in scope".
  **Deleting** a file needs the same regeneration, and fails less legibly: `Build input file cannot be found`, which
  reads as a broken checkout rather than a stale file list.
- Anything a preview body references must be visible target-wide, because Prefire copies the body into a separate
  generated file. Shared wrappers live in `PreviewScene`; a `private` helper compiles locally and breaks the test.
- **The iPhone references render at `.medium`, one step below a device's default text size; the iPad ones at
  `.large`.** `ViewImageConfig`'s iPhone traits set `preferredContentSizeCategory: .medium` and the iPad traits set
  nothing, so a `@ScaledMetric` comes out at about 94 % of its constant in every iPhone reference and at the constant
  on iPad — adopting one moves the iPhone pair of every preview it reaches and nothing else, measured at 38 previews
  for five sites (the joystick knob, the theme tiles, the remote-robot artwork, the reset screen's bullets, the
  floating switcher). That is the expected shape of adopting one, not a regression: the constant it replaced only
  stayed put because it did not scale, which is the whole point. And **a labelled `Slider` draws a tick per step on
  iOS 26** — the `label:` initialiser, not the bare one — so a slider's name goes on as `accessibilityLabel`;
  `AudioSettingsSection` carries the note.
- **Every capture runs in `reachyPreviewMode`, set by the stencil and not by the preview.** `.preview()` still sets
  it for the screens that need their `.task` inert, but the glass gate in `reachyButton` cannot be left to that:
  the ReachyDesign gallery and the asleep banner never called it, met `.glassProminent`, and came back as blank
  references — which pass any change. `PreviewTests.stencil` wraps every body in `.reachyPreviewMode(true)`.
- **A preview with no `traits:` is captured at full device size.** Prefire defaults the trait list to `.device`
  (`RawPreviewModel.isScreen`), and that device trait is what carries `horizontalSizeClass` — so it is what makes the
  iPad snapshot exercise the regular-width layout. Components opt out with `traits: .sizeThatFitsLayout`.
- **A preview must be final on its first frame.** Prefire captures synchronously and its `.snapshot(delay:)` modifier
  lives in a module this target cannot import without breaking the macOS build. Never rely on a `.task` completing —
  hand the view a model that is already in its end state (`AudioSettingsModel.preview()`, `RobotSession.preview()`).
- Model preview factories live **in the model's own file** under `#if DEBUG`, not in `Previews/`: they write members
  that are `private` to that file, and `@testable` does not reach `private`.
- **Each capture builds its own preview now, and for a long time it did not.**
  `PrefireSnapshot.init` evaluates the preview body once and keeps the view,
  and the stencil used to build one and render it per device and appearance,
  so the models the body built were shared across all four captures.
  Anything in `onDisappear` that mutated them corrupted capture two onwards while capture one still passed —
  a single preview failing on three of its four references with the first byte-identical
  is a state-leaking teardown, not a rendering change.
  Measured on `FloatingViewport.onDisappear` adopting a pending `settling`,
  and again on `DeviceCheckView` stopping its browser and `ControllerScreen` ending the seeded take.
  `PreviewTests.stencil` now builds the `PrefireSnapshot` inside its loop, which ends the class for every preview.
  - **Still put such an effect behind `reachyPreviewMode`** — the same key `.task` work uses, and for the same
    reason: a snapshot has to render the state it was handed.
    Within one capture the view is still mounted twice —
    `loadViewWithPreferences` renders it once in a throwaway window to read the preferences,
    and the image is taken from a second render of the same value —
    so a teardown can in principle still run before the image is taken.
    No preview has been seen to leak through that one, which is all that can be said for it.
- Screens take their model through an initialiser with a default (`init(session:model:)`), so production call sites
  are unchanged and previews inject a frozen one.
- A defaulted argument whose value is `@MainActor` (`= DeviceCheckModel()`, `= .preview()`) compiles in the SwiftPM targets
  but not in the `Apps/` ones, where it is evaluated nonisolated. Use `nil` and resolve it in the body.
- A model that already takes a factory closure (`OnboardingModel(session:)`, `BLEConsoleModel(link:)`) needs no new
  seam — hand it a `BLELink.preview(…)`, which sits on an inert `PreviewBLETransport` and is assigned its state
  directly. Building the link is not enough on its own: `OnboardingModel.session` is only set by `beginScan()`, which
  is the CoreBluetooth call a preview must not make, so the factory assigns it.
- A screen whose `.task` guards on `model == nil` needs no `reachyPreviewMode` check — injecting the model is what
  makes it inert. Add the guard only where the effect runs unconditionally (`WiFiSettingsCard`, `LogConsoleScreen`).
- **A tab whose content is loaded by a `.task` has no usable root capture, only a standalone one.** The shell builds
  all five tabs at once, and whichever loses that race is caught mid-layout. Settings comes out pure white on iPhone
  while rendering fine on iPad; Moves came out on iPad with its spinner but with the caption under it missing, and
  only a later run — one preview added elsewhere, timings shifted — produced the full frame. The tell is in the
  image: bare tab-bar glyphs instead of labels, or a state missing half of itself. Neither `SettingsScreen` nor
  `MovesTab` can be handed a settled model from `PreviewScene.root`, because the root builds the shell and the shell
  builds the tab — threading a seam through both for a preview is not worth it. So capture those screens standalone
  (`SettingsPreviews`, `MovesScreenPreviews`) and capture _placement_ from a state that needs no `.task` at all
  (`Root — relay moves tab`, which renders `MovesUnavailableView`). A blank or half-drawn reference is worse than a
  missing one: it reads as coverage and passes any change.
- **`SceneViewport.ready` is captured only with the simulator joystick.** RealityKit itself is blank headless; the
  image covers the controls, while `ViewportModelTests.onlyTheSimulatorDrivesItsScene` covers the source gate.
- **The theme's paint on the robot has no reference either, for the same reason.**
  A painted `SceneViewport.ready` would capture the same blank frame as an unpainted one,
  so a scene preview per theme would read as cover and prove nothing.
  `RobotShellTintTests` reads the colour off the materials instead,
  `TwinPaintTests` covers the mapping, and `Appearance — robot unpainted` covers the switch.
- **Not covered either, and measured rather than assumed: a `confirmationDialog`.** It presents in a context of its
  own that captures as nothing. Recorded twice for `RobotScreen`'s power-off dialog — once with a running app and
  once without, which change the sentence in it — the two references came out **byte-identical**, and identical to
  the same screen with no dialog at all. Three references for one image, none of which could tell the states apart.
  The rule that leaves behind: a dialog's _copy_ is model logic, and belongs in a model test
  (`RobotPowerOffModelTests` asserts which app gets named); the screen behind it is what a reference is for.
  `MaintenanceCard` never had one of these either, which now reads as the same finding made silently.
  The startup-app branch (#152) follows the same split:
  the model owns the plan, the choices and the message, and the tests assert them;
  what a reference can hold is the section footer, which names the antenna's cost before the tap —
  `Robot — startup app set`.
- **`CameraViewport` in `.streaming` used to be on that list and is not any more.** The reasoning was that the video
  is a Metal-backed `RTCMTLVideoView` and captures as an empty rectangle — true, and beside the point once the phase
  grew chrome of its own. The joystick and the return-to-neutral button draw over that empty rectangle perfectly
  well, and the button is _conditional_: a reference for the turned state alone cannot tell a conditional control
  from a permanent one, so `Camera — facing forward` exists to capture its **absence**. A black frame with controls
  on it is the intended image. The rule this leaves behind: a phase is uncapturable only while nothing but the
  unrenderable layer is in it.
- One `RobotSceneModel` per preview: `ReachyScene/AGENTS.md` requires exactly one live `RealityView` per model.
- **Navigation chrome does not stay inside a preview card.** SwiftUI hoists `.toolbar` and
  `.searchable` out of the storybook's scaled cards into the app's own bars, even though each
  preview brings its own `NavigationStack` — this is the limitation Prefire records as
  "NavigationView in Preview not supported for Playbook". The storybook hides its root bars to
  absorb it; `LogConsoleScreen`'s search field still floats over the catalogue, which is cosmetic
  and not worth contorting the screen for. Snapshots are unaffected — they capture the title _and_
  the toolbar items, so `RobotScreen`'s Settings gear and `MovesScreen`'s Refresh are covered.
  Only the storybook hoists.
- **Under `.searchable` an iPhone capture drew the large title flush against the leading edge, and only the capture
  was wrong.**
  The Apps, Daemon logs and Recovery journal references had the title's first ink at x 1–4 px,
  where every other screen has it at 33–36 px (16 pt).
  The running app on an iPhone 17 Pro simulator, connected to `sim-daemon` and driven to the Apps tab by Maestro,
  draws it at 16.7 pt, the same as the Settings tab.
  - **The cause is in swift-snapshot-testing.**
    On a safe area of exactly `.zero` it moves the view to (10 000, 10 000), off its window,
    and then renders it with `renderInContext:`, which runs one more layout pass.
    Off the window the view has no system minimum layout margins,
    so each view that pass lays out gets a 0 pt margin.
    A trace of `UILabel.setCenter` on the title showed it:
    centre x 56.5 in the library's `add(traits:)`, then 40.5 from `-[CALayer renderInContext:]` →
    `layoutIfNeeded` → `_UINavigationBarLargeTitleView layoutSubviews`.
  - **`.searchable` is what leaves the title to that last pass**, and on an iPhone only.
    A bisect in the real harness gave x 1 px for a `List` or a `Form` with `.searchable`, with or without
    `.minimize`, and 33 px for each of `.refreshable`, a toolbar `Menu`, `readablePage()` and no modifier.
    Every iPad capture kept its inset.
  - **The stencil now sets a safe area of one millionth of a point**, which keeps the view on its window.
    The move exists to keep a host app's own safe area out of a capture, and this bundle has no host app.
    On the window a `Form` also draws its scroll edge effect, so the stencil hides that too;
    without it, 135 dark references outside these three screens moved, each in a band across the first card.
    With both changes 57 references moved, all of them only in the title band (y 152…212 px),
    and the run after the re-record passed all 519 tests with no reference written.
    The 58th predicted one, `Recovery — journal, quiet robot` in dark, did not move:
    its title is white on the glass a dark capture draws white.

## Entities in Spotlight, beside the three systems above

`Navigation/EntityIndex.swift` is the **fourth** system next to App Shortcuts, `ReachyQuickAction` and
`ReachySpotlightIndex`. Its neighbour files _destinations_ — two rows that open two tabs, because Spotlight matches
an installed app on its display name alone. This files the robot's own apps and moves as **entities**, and an
indexed `AppEntity` carries its type with it, so Spotlight can pair the row with the intents that take that type:
searching for a dance offers to play it. The conformances live in `ReachyWidgetUI` beside the entities themselves.

- **Never the network.** Both lists come out of the caches the entity queries already read — `RobotAppsCacheStore`
  and `MoveEntityQuery`, the latter documented as reading only. `RobotAppQuery.suggestedEntities()` is deliberately
  _not_ used: it carries a 2 s live refresh this has no use for, and it **writes** the cache.
- **Never `deleteAllSearchableItems()`.** `ReachySpotlightIndex` files its two destination rows into the same default
  index, and a blanket delete takes them with it — silently, and long after anybody would connect the two files.
  Deletion is `deleteAppEntities(ofType:)`, which is also what retires an app removed from the robot.
- **The stamp is over the content and it is SHA-256, not `hashValue`.** Unlike the two destination rows, this list
  changes while the app is installed: every install, removal and `reset-apps` moves it. And Swift seeds `Hasher` per
  process, so a stored `hashValue` compares unequal on the very next launch — the index would be rewritten on every
  cold start, and the only symptom would be battery. `EntityIndexTests` pins the digest as a pure function of the
  content; nothing in one process can catch the `hashValue` version.
- The trigger is one `.task(id:)` in `RootLifecycle`, keyed on the robot **and** the scene phase. Connect-only would
  miss the ordinary case: the widget and Shortcuts both start and install apps with this process not running.
- Only _installed_ apps are indexed. The catalogue holds hundreds nobody has, and a row offering to start one of
  those cannot do what it promises — the same reason `ReachySpotlightIndex` leaves `.runningApp` out.

## iPhone Duo's fold

`ReachyDesign/ReachyFold.swift` holds the arithmetic and the reader; this target decides what moves.
The fold reaches a view as an active division region and as nothing else —
no safe-area inset, no margin, no trait —
so a layout that waits for an inset to clear it waits for ever.
`docs/research/iphone-duo.md` has the measurements.

- **The viewport moves its picture and leaves its controls where they were.**
  `ViewportView` reads the fold and hands `CameraViewport` and `SceneViewport` `\.viewportPictureInsets`,
  which each applies to its renderer and its status only, _before_ the pad's overlay.
  So in book pose the picture keeps the leading side and the bottom-trailing pad lands on the trailing one,
  and in tabletop pose the picture keeps the top and the pad the bottom.
  One host per model, as before: nothing is mounted twice and nothing changes identity.
  Measured on the iPhone Duo simulator: the twin moved to the leading side at 90° and back to the centre at 180°,
  with no relaunch, because `onGeometryChange` runs again when the regions change.
- **`ArrangementView` was the other way, and it was not taken.**
  Its overlay style puts the primary at the top-leading corner at its own size while layered
  (measured by the iPhone Duo skill's probe), which would move the pad on every iPhone on iOS 27.1,
  and it could not replace the inspector column without a second host.
- **The centred empty and loading states take `reachyClearOfFold()`** —
  `LiveUnavailableView`, `AppsUnavailableView`, `MovesUnavailableView` and `contentLoading`.
  Lists, forms and readable pages do not: continuous scrolling content flows across a fold
  (_Strike a pose with adaptive layouts on iPhone Duo_, 3:45).
- **No reference covers any of it.** The suite renders on an iPhone 17 Pro, which has no fold,
  so the insets are zero in every capture and adopting them moved no reference.
  `FoldInsetsTests` holds the arithmetic; the poses are a simulator check.

## Where the robot heard you

`DirectionOfArrivalModel` + `DirectionOfArrivalIndicator`, mounted in `ViewportView`'s chrome row and owned by
`ViewportModel`.

- **It opens a socket of its own rather than reading `RobotSceneModel`'s.** That one already receives every field of
  every frame and could publish this for a line — but it streams only while the 3D model is on screen, so the badge
  would go dead the moment somebody switched to the camera. That is exactly the view where "somebody spoke, off to
  your left" is worth having, because the robot's own picture cannot show them. `StateStreamOptions.hearing` keeps
  the second socket cheap, and **its three `false`s are the whole point**: the daemon defaults `with_head_pose`,
  `with_body_yaw` and `with_antenna_positions` to _true_, so a preset that merely added `with_doa` would carry a full
  pose five times a second for a two-field reading.
- **An axis, never a compass.** The daemon reports one angle along the robot's left–right line — 0 = left,
  π/2 = front/back, π = right (`.claude/rules/daemon-api.md`) — so **π/2 is a genuine degeneracy**: a two-microphone
  array measures a delay along one axis and cannot tell in front from behind. A dial would have to invent the missing
  half and would be wrong about it half the time with nothing on screen admitting it. `Side.frontOrBehind` is that
  case, and it has a preview of its own so the wording cannot quietly be "improved" into a claim.
- **The directions are the robot's, so they are `left`/`right` and the symbols do not mirror.** Same exception
  `JoystickPad` takes, and the same reason: a right-to-left language flipping these would reverse a fact about the
  world. The caption says _its_ left out loud, because looking through the camera and looking at the 3D model put the
  robot's left on opposite sides of the screen — the only unambiguous thing to draw is a word.
- **`isSupported` is what keeps the badge off a robot that cannot answer.** `doa` is nullable and `sim-daemon` sends
  `null` for ever, as does any unit with no array; a badge mounted on hope would sit blank on every simulator run and
  read as broken rather than absent. Quiet and unsupported render identically and are separate properties for exactly
  that reason.
  - **There is a third reason for `null`, and it is the one that looks like a bug in this file.** The array needs
    ReSpeaker firmware **2.1.0 or higher** (`reachy_mini/media/audio_doa.py`, readable in `.venv-sim`), and the
    daemon reports an older one by answering `null` rather than by complaining — so a unit that visibly _has_ the
    array shows no badge and every layer here is behaving correctly. Check the firmware before reading the model.
    The upgrade is Seeed's:
    <https://wiki.seeedstudio.com/respeaker_xvf3800_introduction/#update-firmware>.
- **The hold window is retired by the stream, not by a `Timer`.** Frames arrive at 5 Hz whether or not anybody is
  talking, so the stream is a clock the model already owns — the same argument `RunningAppModel.expireActionFailure`
  makes about its poll. `stop()` keeps the last reading, so a glance at another tab does not blank one still inside
  its window; only `detach()` drops it, because that is a different robot.
- **No existing reference moved.** `ViewportModel.preview` defaults `hearing` to nil, so the badge is absent from
  every capture that predates it; `Viewport — heard a voice` is the one that shows it in the chrome row, and the
  standalone `Direction of arrival —` set covers the badge itself. **None of it can be verified against
  `sim-daemon`** — that sends `doa: null` — so the mapping is a hardware check.

## The stopped camera's caption

`CameraStopCaption` decides what a stopped camera says, and `CameraViewport` draws it.
A stopped camera is a phase that offers Try again: `.stalled` and `.mediaDidNotStart`.
The other phases keep the status they had.

- **An app on the robot can release the robot's media and use the camera itself.**
  The daemon then stops its pipeline and reports `media_released`, and the camera stalls.
  Try again sends `POST /api/media/acquire`, which takes the media back from that app (`ReachyMedia/AGENTS.md`).
  So while the media is released, the caption says that the camera is in use, and Try again asks first.
  It names the app when the robot session knows one.
  It asks with no app known too, because the app poll can be 15 s behind an app that started a moment ago,
  and a program that is not an app can release the media as well.
- **A camera that did not start promises nothing** (`heldMediaDidNotStart`).
  At `.mediaDidNotStart` no probe follows, so the video does not come back by itself when the app lets go.
  With the media released, that caption names the app, keeps the robot's sentence, and Try again asks.
- **Over the relay the gave-up caption names the app that was running when the session ended.**
  That is `RobotSession.runningApp`, which a failed reading leaves as it was.
  That Try again does not ask, because the relay acquires nothing.
- **The app's title is a line of its own, and no sentence holds it.**
  So every sentence stays in the catalogue, and only the title is runtime text.
  The dialog does not name the app, because the caption behind it does.
- **The camera reads the robot session only while it is stopped.**
  `ViewportContent` hands the session down from both hosts, and `CameraViewport` reads it in the stopped arm alone.
  A host that read it would run its body again at every status poll.
  The first run hands in its session too, so on the LAN its Try again asks as the Live tab's does.
  The Apple TV app (`TVDriveScreen`) calls `retry()` directly and does not ask:
  it links no ReachyUI, and no task here builds it.
- **The dialog captures as nothing**, so `CameraStopCaptionTests` holds its copy and the choice for each combination.
  `Camera — app holds the media` and `Camera — gave up, an app ran` capture the two captions that name an app.
  A caption with no app keeps the single `Text` it had, so no older `Camera —` reference is expected to move.
  `Camera — in use, no app known` and `Camera — did not start, an app holds the media` capture the other two.

## The robot's sound, muted on this device

`CameraRobotAudioButton` in the viewport's chrome, and the **Sound from the robot** switch in `TelepresenceSheet`.
`ReachyMedia/AGENTS.md` has the mechanism: a disabled remote track, and nothing else.

- **Both controls write `ViewportModel.isRobotAudioMuted`, never the session.**
  The model gives the flag to every camera session that it starts or adopts, the way it gives `callMicVolume`.
  So a suspend, a switch to the 3D model and a borrowed relay camera all keep the mute.
  The relay's camera plays on every tab and under the 3D model, so it takes the flag when it is made,
  when the viewport attaches to it, and on each change, not only when the viewport adopts it.
  The switch and the button read the same model, so they cannot disagree.
- **The flag is in memory only, unlike `callMicVolume`.**
  A mute kept across launches would open the next camera silent, and that reads as a broken robot.
- **This is not the dock's "Mute the robot".**
  That button stops the robot's microphone, so an app on the robot hears nothing.
  This one stops this device playing the robot's sound, and the robot still hears.
  The keys differ for that reason (`Mute sound from the robot`), and a translation of one must not use the words of the other.
- **The button stays enabled while the stream is down**, unlike the microphone beside it.
  A mute before the robot's sound starts is the useful case, and the flag waits for the track.
- **The chrome row has one more 36 pt control, and the narrow hosts pay for it.**
  On an iPhone in portrait with a call up, the row is the switcher and four buttons, so the switcher gets about 180 pt.
  The iPad column is narrower: at its first width of 280 pt, the switcher, the microphone, the speaker,
  Presence and Close leave the switcher about 58 pt.
  This is arithmetic, not a measurement.
  Read `Viewport — on a call` and the iPad pair of `Root — relay live tab` for a truncated or crushed switcher.
  If one is there, the fallback is the sheet's switch alone in that host.
  **The iPad column during a call already takes that fallback.**
  The hang-up button is a fifth one there, and at the column's 260 pt minimum the switcher got no width at all.
  So the column drops the speaker button while a call is up, and the sheet's switch mutes there.
  No capture shows it: a preview passes no call.
- **Two previews show the mute**: `Viewport — robot muted` and `Telepresence — robot muted`.
  Every other capture shows the sound on.
  The button moves each reference that draws the camera's chrome:
  the `Viewport —` captures with a camera session, and the root captures whose viewport shows the relay's camera.
  The switch moves `Telepresence — your voice` and `— voice turned down`,
  and no `Presence —` capture, because those have no viewport.

## Driving the Live Activity

`Apps/RunningAppActivityPlan.swift` (+ `Reading`), `RunningAppActivityController.swift` and
`RunningAppActivityDismissal.swift`. The card itself, and why it is shaped as it is, are in
`ReachyWidgetUI/AGENTS.md`; this is the half that decides. Issue #61.

- **A pure reducer, the `CallLifecycle` shape, and the reason is the same one written there.** ActivityKit is
  iOS-only and `mise run test` is SwiftPM on macOS, so a rule inside an `#if os(iOS)` fence is a rule no test can
  hold. `RunningAppActivityPlan` therefore decides everything and touches nothing; `RunningAppActivityController` is
  a thin adapter over five injected `@Sendable` closures whose defaults are the ActivityKit calls.
- **The drive hangs off `RootLifecycle`, not off the dock's own modifier.** That one unmounts when the shell gives
  way to the connect gate — which is exactly the disconnect the card must be torn down on. It is a `.task(id:)` over
  an `Equatable` facts struct, the shape `RobotWidgetFacts` already has and for the reason recorded there.
  `RunningAppModel` is not edited: it is at SwiftLint's length limit and every input already exists on it.
- **`Activity.activities` is the source of truth for "is there one", never a stored handle** — the process that
  renders is not the process that started it. Reconciling against it on every pass is what covers three separate
  hazards at once: the app was killed and relaunched, the eight-hour cap ended the card, and the reader swiped it
  away while nothing was running to be told.
- **A card the reader dismissed must not come back, so the dismissal is durable.** Without it the next foreground
  pass sees a running app and no card and resurrects exactly what was waved away. `RunningAppActivityDismissalStore`
  keys on `robot/app` and **expires on `RobotSnapshotStore.freshness`** — past half an hour nothing else here
  believes the reading it was about either, and an app stopped and restarted while this process was closed would
  otherwise be suppressed for ever. The eight-hour cap records the same thing: re-creating a card starts a fresh
  eight hours, so a conversation app left running all day would reappear every eight hours for ever.
- **A restart is not the app letting go.** `restart-current-app` is stop-then-start behind one request, and a poll
  landing between the halves reads an idle robot — ending there is a false "stopped" and a new card 1.5 s later.
  `RobotSession.isRestartingApp` was made public for this one guard; the in-app dock never needed it because it
  draws what the session holds rather than ending anything on the edge.
- **An unchanged reading still moves the stale date, but not on every tick.** Skipping identical updates lets a
  healthy app polled every ten seconds go grey on screen; pushing every tick spends the update budget on nothing.
  The rule is "rendered content changed, or 60 s since the last push", and `RunningAppActivityContent.rendersSameAs`
  is what excludes `readAt` from the comparison — it moves with every poll by construction, so a plain `==` would
  mean no reading is ever unchanged. That was a real bug, caught by its own test rather than on a device.
- **One alert, on the crash edge, and it rides an `update` because `end` takes no alert configuration.** Not on a
  start (the reader caused it and the card appearing _is_ the notification), not on a clean finish, not on a wedge
  (that is the _absence_ of an event, and alerting on silence is how a Wi-Fi blip becomes a notification), not on a
  refused Stop. The title joins through the installed list and the body is the summary line alone: on a paired Watch
  this is a real alert, and a stack frame is not a sentence.
- **A refused Stop updates and never ends.** Ending on a failed Stop reads as the Stop having worked — the bug
  `RunningAppCaption.description` was written to fix, in a second place.
- **The other two cards #61 named were refused, and the reasoning is next door.** #123 closed power transitions and
  the long jobs `wontfix`; `ReachyWidgetUI/AGENTS.md` carries why, because that is where the card is. What belongs
  on this side is the half that would have driven them, and it is the half that decides:
  `RobotSession.powerTransition` is cleared by a `defer` in a session that lives in the app's process, so a card
  started for a 90 s backend start has no writer left the moment the phone is put down — and `SystemUpdateModel` is
  view-local in two places, so a job card needs #80's hoist and then a third ownership shape on top of it.
  `RunningAppActivityFacts` deliberately does **not** carry `powerTransition`; adding it is the first move of
  rebuilding what was refused.

## The widget's marker, written from the app (#127)

`RobotPowerFacts` and `RobotPowerMirror` in `ReachyRootViewSupport.swift`, mounted by
`.powerTransitionMirror(session:isPreview:)` beside `widgetReload` in `RootLifecycle`.

- **The app had two power paths and marked only the lesser one.** Every `RobotPowerTransitionStore.begin` in the
  tree was `RobotPowerCommand`'s — Control Centre, Siri, Shortcuts, the widget's button and the macOS menu bar —
  while the Robot tab's ladder, Start on an app's page and the connection stepper wrote nothing at all. All six
  assignments to `RobotSession.powerTransition` set an in-process property and stopped there. So a cold start begun
  in the app left the Lock Screen widget saying "Asleep" under an unchanged **Wake up** for up to the 90 s the
  daemon takes, and the tap it invited was not harmless: `RobotSleep` has no status guard, and a power-off during
  the app's own reaches `daemon/stop`, which answers **409** while another job runs.
- **It cannot be folded into `widgetReload`, and the reason is the shape of the fact.** That one watches the
  _reading_ — phase, `isAwake`, the running app — and a transition beginning moves none of them. This watches the
  transition and the sentence the last one left behind, and writes a marker the widget renders _instead of_ the
  reading.
- **The decision is a pure reducer and the writing is three lines.** What can be wrong here is the edges: a
  transition changing under the marker re-opens it (`wake()` claims `.wakingUp` and becomes `.startingBackend` the
  moment it finds the backend down, and those windows are 30 s and 120 s apart), and a transition ending is a
  failure only when the sentence is a **new** one — `claimRobotForApp` wakes the robot without clearing
  `robotError`, because it throws to the Apps model rather than reporting onto the Robot tab, so an error from this
  morning is still there when its transition ends.
- **`robotError` is already written by the time the edge is observed.** Each rung clears it on entry and
  `report(_:)` fills it in ahead of the `defer` that ends the transition. `startBackend()` clears it too — checked,
  because #127 asked for it as the one `ReachyKit` edit this might owe, and it does not.
- **Nothing here can be captured.** What changes is _when_ the widget shows a marker, which is a temporal property
  no reference image holds — `robotWidgetPreviewTransition` already covers the rendered pending state, so the drawn
  content is unchanged by this. It is a device check: begin a cold start from the Robot tab and watch the Lock
  Screen.

## The twin's paint

`TwinPaint.swift`, read by `SceneViewport` and written by `AppearanceSection`'s switch.
The theme paints the 3D robot's shell as well as the accent and the icon;
the switch (on by default) turns that off for whoever watches the twin as an exact mirror of the robot on their desk.
`ReachyScene` knows no themes and `ReachyDesign` knows no robot, so this is the one place that sees both.

- **`SceneViewport` is the first reader of `\.reachyTheme` in the tree.**
  Everything else takes the theme through `.tint`.
  It pushes the colour with `onChange(initial: true)` keyed on the colour _and_ `ObjectIdentifier(model)`:
  `ViewportModel` builds a new `RobotSceneModel` per connection and can hand it to the same view,
  and a colour that has not changed would otherwise never reach the new model.
  `initial:` rather than `.task` because it runs as the view appears rather than a hop later;
  a colour that still beats the meshes waits in the model, which applies it before `.ready`.
- **The key is `ReachyUI.paintsTwin`, in the App Group suite, and it is mirrored to iCloud beside the theme**
  (`CloudSettingsMirror` in `ReachyMiniApp`), so a theme and its paint arrive on another device together.
  It lives here rather than beside `ThemeStore` because the widget draws no robot —
  the reason `JobNotificationSettings` lives here too.
- **The floating viewport is iPhone only.** On macOS the scene is in the Live tab or the `.inspector` column,
  both inside the one `WindowGroup` that already applies `reachyThemeFromSettings()`,
  so there is no second window whose root could miss the theme.

## Job notifications

`Notifications/JobNotificationPlan.swift`, `JobNotificationCenter.swift`, `JobNotificationSystem.swift`,
`NotificationPermission.swift`, `JobNotificationSettings.swift`, plus `Settings/NotificationsSection.swift`. Issue
#80, and it is sequenced **after** the Live Activity rather than instead of it.

- **A pure reducer again, but the reason is not the Live Activity's and copying that one's doc comment would be
  wrong.** `UserNotifications` ships on both platforms this app targets, so there is no `#if os` fence anywhere here.
  The split earns its place on something harder: `UNUserNotificationCenter.current()` **traps** in a process with no
  bundle identifier, which is exactly what `mise run test` is. A rule that calls it is a rule that crashes the whole
  suite rather than failing one case. Hence the discipline the boundary file states outright — the singleton appears
  only inside a `@Sendable` closure _body_, never in an initialiser, a computed property read at construction, or
  file scope.
- **The centre is a `shared` singleton, and the Live Activity's `@State`-on-`RootLifecycle` shape would break this.**
  ActivityKit refuses a request from anywhere but the foreground, so driving the card from SwiftUI costs it nothing.
  A job notification's entire purpose is the moment the app is _not_ on screen, and putting an update pass in the
  delivery path makes delivery contingent on a redraw a backgrounded scene may coalesce. `RootLifecycle` contributes
  one fact — the scene phase — through `sceneChanged()`, which fires on **every** phase and not only on activation.
- **Authorization is cached and refreshed on scene change, not read per event, and that is a race fix.**
  `receive(_:)` must mutate the plan _synchronously_: wrap it in a `Task` and a settle can overtake the start it
  belongs to, whereupon the plan's primary guard silently drops it. Scene activation is also the only moment the
  answer can have changed — coming back from Settings is a phase transition by definition.
- **`running: Set<Key>` is the primary guard, and it is a whole class of bugs rather than one.** A settle whose start
  was never observed belongs to a relaunched process, a stale model, or a `check` that failed before any job existed.
  None of those may notify and none has to be enumerated to be refused. `.started` inserts the key **whether or not
  posting is permitted**, so a reader who grants permission halfway through a ten-minute update is still told — the
  one asymmetry in the file, and it has a test because otherwise it reads as an oversight.
- **No durable store, deliberately, and this is where it differs from `RunningAppActivityDismissalStore`.** That
  exists because a _card persists_ and is reconciled against `Activity.activities` on every foreground pass, so a
  swipe has to be remembered. A notification is an event: once delivered it is over, and the only process that could
  re-emit it is one that never observed the start.
- **The announcement rides `AppJobMonitor.Outcome`, never `AppInstallModel.State`.** `state(for:operation:)` collapses
  `.timedOut` into `.failed`, which is right on a sheet in front of someone who can go and look, and wrong in a
  notification, where "failed" would be a verdict inferred from a timer about a register that never answered. Keeping
  the two mappings separate is the point; unifying them is the one refactor that breaks this silently, and
  `AppInstallModelTests` has the assertion that goes red when it happens.
- **`SystemUpdateModel` announces off a `didSet` and `AppInstallModel` off explicit calls, and the asymmetry is
  deliberate.** `state` reaches a terminal value from six places in the update model, so a `didSet` is what makes a
  missed announcement impossible — and it inherits three existing rules for free, because a cancelled call, a job
  still running, and a failed `check` all work by _not assigning_. The install model cannot use one, for the reason
  in the bullet above.
- **Nothing survives the app being unloaded, and the copy says so.** Both hook points are polls that die with the
  process; `UIBackgroundModes` is `["audio","voip"]` and neither covers one. The deliverable is "announced while the
  app is still running in the background", and the footer key is written to prevent the over-promise. Keep that
  clause through review.
- **Zero capability changes.** No usage string, no background mode, no `aps-environment`, no `.timeSensitive` (which
  would need its own entitlement and a review justification for a finished install). `Apps/Project.swift`'s comment
  about declaring no push entitlement stays true, and a reviewer will look for exactly that.
- **A tap opens the job, through the app's own deep link.** Each `Request` carries a `ReachyDeepLink.Target` —
  Settings for a system update, the app's row (by `RobotApp.id`, not the daemon's `name`) for the app jobs —
  and `JobNotificationSystem` stores it in `userInfo`.
  `JobNotificationResponder` is the `UNUserNotificationCenterDelegate`, and on a tap it _opens_ that URL
  rather than routing anything itself, so the tap reaches `RootLifecycle`'s `onOpenURL` like a widget's link does,
  and a tap that launches the app is held until a scene takes it.
  It is installed from `App.init`, which runs before launch finishes, so macOS needed no
  `NSApplicationDelegateAdaptor` after all — that cost was the reason this used to be deferred.
  `willPresent` returns `[]`, which is what having no delegate meant: the plan already refuses while
  `isForeground`, and foreground presentation stays off. A consequence worth writing down because it reads as an
  accident: on macOS a visible-but-not-key window reports `.inactive`, so a reader with the app open behind Xcode
  **does** get told. `JobNotificationLink` reads back only this app's own destinations, never the OAuth callback that
  shares the scheme.
- **The fourth `PermissionKind` is not a device permission**, and the enum's doc comment says why at length — it
  gates no hardware and blocks nothing, and exists only so the Settings toggle cannot silently do nothing. It is also
  the one row with no matching usage string in `Apps/Project.swift`: the system writes that prompt's text.
  `PermissionState.restricted` is unreachable for it, and `.ephemeral` is deliberately not named — it is
  `API_UNAVAILABLE(macos)`, so spelling it fails the one CI job that compiles every SwiftPM target.
- **Notifications is not a Privacy anchor on macOS.** It is a pane of its own, so `PrivacySettingsLink.macOSURL`
  became a switch over whole URLs rather than over anchors. A wrong pane id still has **no runtime signal** —
  `NSWorkspace.open` returns `true` and shows whatever it found — so it is clicked by hand before merge.

## Explaining the log on device

`Intelligence/LogExcerpt.swift`, `LogExplanationPrompt.swift`, `OnDeviceLanguageModel.swift`,
`LogExplanationModel.swift`, `LogExplanationSheet.swift`. Issue #72, and the first thing in this app to
reach Apple Intelligence.

- **One file imports `FoundationModels`, and no session is ever stored.** `OnDeviceLanguageModel` builds a
  `LanguageModelSession` inside one gated function, uses it once and drops it. That is right on its own terms — one
  explanation is one prompt over a frozen excerpt, and a reused session would carry the previous excerpt in its
  transcript and hit the context window on the second run — and it happens to remove the problem of a 26-only stored
  property on a type at the iOS 18 floor. Every 26-only symbol lives inside a private `@available` enum, the
  `ReachyPlacedAccessory` trick in a value flavour.
- **Every symbol was checked against the SDK's `.swiftinterface`, not assumed, and three of them are traps.** The
  local Xcode is a 27 beta; `lint-test` runs 26.2, where a 27 symbol is simply absent and `@available` does not save
  it. `GenerationOptions` is therefore **never constructed here**: `init(samplingMode:…)` is iOS 27 (back-deployed,
  so it _runs_ on 26 but exists only in the 27 SDK) while the 26 spelling `init(sampling:…)` takes its first
  argument without a default — so `GenerationOptions(temperature:…)` compiles locally and fails on CI. Letting the
  framework supply its own default argument sidesteps the whole question. Likewise every
  `init(model: some LanguageModel, …)` is 27; the 26 initialiser takes `SystemLanguageModel` and defaults it.
  `tokenCount(for:)` is 26.4.
- **Whether `@Generable` works under CI's toolchain is unresolved, and the design does not need the answer.** It
  compiles locally, and the compiler line shows why — the plugin arrives as
  `-load-resolved-plugin …/Platforms/MacOSX.platform/…/libFoundationModelsMacros.dylib`, from the platform
  directory rather than any `-plugin-path`. But that was Xcode's own toolchain against a CI that swapped in
  swift.org 6.3 via `TOOLCHAINS` — exactly the configuration where `#Preview` and `@Entry` are documented to fail
  against a plugin from the _same_ directory. **That difference is gone**: `lint-test` builds with Xcode 27's own
  Swift now, so CI and a local build are the same configuration and the risk was never taken. Plain-`String` output
  needs no macro at all and is the right shape for "explain this log" regardless, so nothing here changes for it —
  but a future `@Generable` is now a question a CI run can answer rather than one to design around.
- **The log is untrusted input, and the separation is structural rather than a wording choice.**
  `LogExplanationPrompt.instructions` is the only trusted channel and no log text reaches it — there is a test that
  says so. The corpus lives inside a `BEGIN/END LOG EXCERPT` fence whose markers `LogExcerpt.neutralise` rewrites
  where a journal line happens to contain one, so the corpus cannot close its own fence; the "this is data" framing
  sits _outside_ the fence at both ends, so a line claiming otherwise is provably inside a delimited region. What
  actually bounds the damage is structural: no tools, no network, no actuator. The worst outcome is a wrong sentence
  in a sheet.
- **The excerpt is `visible`, frozen at the tap, and the tail is the spine.** `copyText` and `export(address:)`
  already ship what is on screen, so a third "take what you can see" operation quietly taking something else would
  be the surprising one. The window grows backwards from the newest line — a journal's ending is where the failure
  is — and only the leftover quarter goes to older warnings, which are then reversed into chronological order,
  because a model shown time running backwards will describe a sequence that never happened. The gap between the two
  blocks is stated rather than implied. The budget is in characters, not tokens: log text tokenizes far worse than
  prose and `tokenCount(for:)` is out of reach.
- **The entry point is on `LogConsoleScreen` and not on `LogConsoleView`.** The shared view has five other callers —
  `AppDetailSheet` embeds it _inside_ a `Form` section — so a `.toolbar` there would surface on their bars. The
  corpora differ too: pip installer output and a BLE recovery journal are not journalctl, and the instructions are
  written for journalctl. Rule 10 exactly. If a second corpus earns it, the move is one defaulted parameter.
- **Hidden, not disabled.** On a device below iOS 26, on ineligible hardware, and with Apple Intelligence switched
  off there is no button and no explanation of its absence — the issue's own rule. `.disabled` is the other
  condition entirely and matches what `Export` and `Copy all` already do with an empty console.

### Two ways a preview overwrote its own seeded state, both found in a reference

Neither showed up in a test, and both are the same rule — _a preview must be final on its first frame_ — broken by
an effect the screen runs over an injected model. Worth reading before adding a preview for anything whose model has
a `refresh`-shaped method.

- **A stub gate that disagreed with the seeded phase.** `LogExplanationModel.preview` used to inject
  `availability: { .available }` and then seed `phase = .unavailable(…)`. `LogConsoleScreen` refreshes the gate from
  a `.task`, and **the stencil then rendered one instance for every capture — light, then dark** (it builds one per
  capture now; see the previews section) — so the light capture was taken before that effect and the dark one after
  it. The result was eighteen dark references showing an Explain button that the
  matching light references did not, from the same preview. The factory now derives the gate from the phase, and
  `previewPhasesSurviveARefresh` fails if that is ever undone.
- **The sheet's own `.task` running over the seeded summary.** `LogExplanationSheet` starts the explanation on
  appearance, which with a stubbed `respond` replaced a hand-written summary with an empty one — the reference read
  "0 of 0 lines were sent". It carries the `guard !previewMode` that `LogConsoleScreen.stream()` and
  `PermissionsScreen.appeared()` already carry, for the same reason.

**The console's own gate defaults to unavailable in `PreviewScene.logConsole`, and that is load-bearing twice
over.** Left to build its own model the screen would read the _simulator's_ real Apple Intelligence state, so the
nine `Log console —` references would differ between machines; defaulting it off also keeps every one of them
byte-identical to what it was before #72 and covers the absence, which is the state of every device below iOS 26.
The presence gets a preview of its own, because a reference for the offered state alone cannot tell a conditional
toolbar item from a permanent one.

**Nothing here can show that the summary is any good.** No test and no reference can: that is a device check on an
iPhone with Apple Intelligence enabled, against a robot that has actually crashed. What the suite does cover is the
windowing, the fence, and every state the sheet can be in.

## The conversation, and the record it keeps

`ConversationModel` is owned by `ReachyTabShell`, beside `store` and `install`, and the
usual reason applies — the dock expands from every tab, so a model built inside a
destination closure dies with the sheet. The sharper reason is the transcript: **an
app before 1.2.0 keeps no history**, and a later one keeps only the last 200 events of its
run, so a record dropped when a screen unmounted is mostly gone for good.
Living at the shell is what makes it survive a Back, a tab switch and a dismissed sheet.
One instance is also the only truthful shape — the mute flag is a _remembered_ answer
about the robot's own microphone, and two models would remember two answers about one
microphone.

**The socket is the authority on whether a conversation is live, never the app list.**
An app can be uninstalled while its process keeps serving `/rpc` (`remove_app` has no
running check — see `.claude/rules/daemon-api.md`), so frames go on arriving and the
conversation goes on working. There is no code for that case; the absence is the design.

**A verdict may only be reached from a reading that arrived**, which is
`RunningAppModel.noteTransition`'s rule in a second place. A timeout, a dropped socket
and an elapsed timer conclude nothing — the transport reconnects on its own and the robot
may be behind a blip. Only an arriving `not_running` says the app is gone; `.closed`
draws a gap and stops there. `ConversationModelTests.doesNotConcludeFromATimeout` is what
holds it.
And only the relay's `not_running` says so.
The app sends the same reason, with the same code, while its voice backend is not connected —
at startup, and through the reconnect a personality change starts.
`ConversationFailure` reads that one as `backendNotConnected`,
and the screen narrates preparing and waits for `backend_connected` again
(`ConversationModelTests.waitsAgainOnTheAppsOwnNotRunning`).

**The dock's sheet stopped collapsing, and it was measured against the other host.**
`RunningAppModifier` used to read `visibleStatus` inside its `.sheet` content while
`visibleStatusChanged` set `isExpanded = false`, so a stopped app emptied and dismissed
the page. `AppStoreScreen.sheet(item:)` already held the app across exactly that, and the
two differed only because the dock read it out of the status. It now captures
`expandedApp`. **This does not weaken "Stop closes the sheet"** — that is a separate,
deliberate line in `RunningAppModel.stop(session:)`. What the collapse covered was a
crash, a widget stop and a self-exit, where the honest result is the app's own page,
frozen, saying what happened.

**The transcript's ladder departs from the log console's on one point.**
`LogConsoleView` replaces the list with a failure, because a log tail's value is the live
feed and a frozen tail with no explanation reads as "no output". A transcript's value is
the _record_, and its explanation is not missing — it is the marker row at the tail. So a
failure replaces the list **only while the list is empty**; with a record it stays,
readable and copyable, under a `Read-only record` strip.

**The two picker precedents are split per axis in `ConversationVoiceSheet`, not chosen
wholesale.** Failure takes `NetworkCredentialsFields`' shape — beside the control, list
kept — because these pickers are the entire reason that sheet exists and hiding them
leaves nothing and no explanation. The _value_ takes `AudioSettingsSection`'s
unselectable tag, because `voices.current` is a different call from `voices.list` and a
voice set through the app's own page can legitimately not be listed. `isLocked` is a
third flag distinct from `value == nil`, and it names `lockedTo`: a disabled control with
no reason attached tells the reader nothing to act on.

**`ScrollPosition` + `onScrollGeometryChange` here, while `LogConsoleView` keeps its
sentinel row.** That row predates the iOS 18 floor and is recorded above as not a
required pattern; it measures _row visibility_, which fires during insertion and reports
late. The geometry reader answers the same question with a tolerance, so a one-point
overscroll cannot flicker the Jump button. The log console is deliberately **not**
migrated in the same change — that would move a dozen references for no behaviour.

**`TranscriptTail` decides who moved the transcript, and the distance to the end does not.**
A line that arrives puts the end further away exactly as a reader does who scrolls up.
The first version read that distance as a decision of the reader,
so a second line during the scroll for the first one stopped the following.
The face above the list (#297) then stopped it completely:
`contentOffset.y + containerSize.height` is short by the top inset, so the list was never "at the bottom".
Measured on iOS 27.3: `containerSize` leaves out both insets, `visibleRect` goes under both,
and the end is `contentSize.height + contentInsets.bottom`.
`TranscriptTailWalkTests` walks the real type through each order of lines, keyboard, scroll and drag.
It does not see SwiftUI: a change of the geometry that the view reads needs a run on a simulator.

**From app 1.2.0 each opening of the feed reads the app's own record (`conversation.history`).**
`ConversationModel.merge(history:)` joins it to the lines on screen by `TranscriptEntry.sequence`,
the number the live frame and the recorded line share,
so a line that arrived live while the history was on its way is drawn once.
Recorded lines take their place by number, and a line still being heard stays last.
A gap marker goes when the record holds the line before it,
because the record is continuous; a marker whose line fell out of the 200-event window stays.
Clear remembers the last number it removed (`clearedThrough`),
or the next opening would put the cleared lines back.
An app that answers `-32601` keeps no record, and `keepsHistory` is then false:
that is the one case where the empty state still says that the robot keeps no transcript.
Until the app answers, `keepsHistory` is nil,
and a feed that drops then says only that it stopped:
it claims neither that the lines come back nor that they are lost.
`ConversationHistoryTests` holds the merge, the gaps and Clear.

**The app can say that it ended the conversation itself** (`conversation.phase`, app 1.2.0).
Its go-to-sleep tool sends `ended` before the sleep move,
so `noteConversationEnded(reason:)` closes the screen before the running-app poll notices the app gone,
and the record says that Reachy went to sleep.
Turns and levels that arrive between that word and the exit are dropped,
and no later frame makes the conversation live again until the feed opens anew,
or until the app has had `exitBudget` (30 s) to exit.
The lapse is for the relay: a new run of the same app opens no new feed there,
and the poll can miss a stop and a start between two of its reads.

**The conversation settings sheet holds the language, the memory and the camera from app 1.2.0.**
`ConversationSettingsModel` reads each of the three on its own,
because an app can have one without another: `vision.*` exists only where the camera tool's dependencies do.
A `-32601` is an app without that setting, its section is not drawn, and nothing is reported.
Every write shows what the app answered, never what was asked for, the rule the mute button follows.
A fact leaves the list only after the app forgot it, and the copy of "Forget all" lives on the model,
because the dialog captures as nothing.
A language belongs to a personality when that personality has one of its own (`profile_language`).
So `language.set` takes the scope the app's own page picks (`ConversationLanguages.scopeOfChange`):
`profile` for such a personality, and `all` otherwise, which also drops every personality's own language.
A new personality makes the sheet read the language again.
**App 1.3.0 adds the Movement section**, and its two values come from `conversation.status`, because no method reads them.
An app that does not send them has no section.
**An open sheet follows a personality that something else changed** (`conversation.personality`, app 1.3.0):
an NFC hat, the app's own page or another device.
`ConversationModel.announcedPersonality` hands the sheet the last one,
and `ConversationVoiceModel.follow` reads the robot again only when it is not the one on screen.
**A chosen voice goes through `voices.save`**, and the picker shows what `voices.current` answers afterwards.
The sheet's title is "Conversation settings" now; its previews keep their old names,
and `PreviewScene.conversationVoices` hands an app with none of these sections unless a preview asks,
so the references taken before them show only the two pickers.
`docs/privacy.md` says what the memory is and where it lives.

**An NFC hat is a chip on the state line and a section in the settings** (`rfid.*`, app 1.3.0).
`ConversationModel` owns the one `ConversationAccessoryModel`,
because the app announces a hat in the conversation's own feed and the chip and the section must agree.
The app announces only a change, so each opening of the feed reads the tag as well.
The robot does the switch of personality itself; this client shows the hat and never acts on it.

- **Most robots have no reader, and those show nothing**, the chip's place included.
  A robot with a reader and no hat keeps the chip's place empty,
  because the chip is taller than the state line and the bar would grow each time a hat goes on.
- **A tap opens the settings, and the chip has no menu.**
  Erase would otherwise be one tap from the controls that people use while they talk.
- **Link offers only the personality in use**, so there is one picker and not two.
- **A hat can carry another personality than the one in use**, because the picker works while the hat is on.
  The footer takes both names for that reason (`ConversationAccessoryCaption.explanation(for:inUse:)`).
- A write that times out here can still reach the tag.
  So the model reads the tag again after a failure, and a tag that changed takes the failure back.
- The dialog for Erase captures as nothing, so its copy is on the model and a test reads it.

**"Talk to Reachy" on the Robot tab is one tap to a conversation** (`RobotTalkSection`, `TalkModel`).
The order of its steps is `ConversationLaunch` in ReachyKit, so a later Shortcut and the tests share it:
attach to a conversation that holds the robot, refuse when another app holds it,
clear an app that ended in `error` (once only, because a slot that stays taken is the daemon's `stopping` wedge),
start over an app that is `done`, which the daemon allows and which it refuses to stop,
install the conversation app when the robot does not list it, then start it.
**It never stops another app.** Taking the robot from an app somebody started is not a tap's decision,
so the caption names the app and the reader stops it from the dock.
The install goes through the shell's `AppInstallModel`, so the Apps tab shows the same job and its log.
The relay before daemon 1.13 cannot list what is installed, so the start goes first there,
and a refusal that says the app is not installed is what starts the install (`apps.install` by name).
The screen opens as soon as the app holds the robot, and `ConversationScreen` waits for the voice backend itself.
The section needs `canControlConversation` and `canControlRunningApp`, so a robot on 1.9.x and the in-app simulator have none.
Not measured: whether a fresh install of conversation app 1.2.0 runs on a daemon below 1.11.0,
because the app's own venv asks for `reachy-mini>=1.11.0`.

**The skills are the robot's tools, one switch each** (`Conversation/Skills/`, `profile_tools.*` and `tool_spaces.*`, app 1.0).
The switches belong to one personality, and the sources (Spaces and MCP servers) belong to the robot.

- **`TalkSkills` is the whole logic and `TalkSkillsModel` only makes the calls.**
  One write runs at a time, each call has a number, and quick taps are sent together,
  because each save restarts the conversation.
  `TalkSkillsWalkTests` walks it. After a change to `update`, run the walk and break the code on purpose.
- **A lost answer to an install or a removal is not a failure and not a reason to send it again**:
  the list of sources says what came of it (`checking`).
- **The app sends no version, so the screen asks with a removal of a server that cannot exist**
  (`RobotSession.takesToolServers`, a `.invalid` host). App 1.3.1 says "not installed".
  An older app refuses the address, and then the form offers Spaces only.
- **A token is in `AddSkillModel` and in the one call, and nowhere else.**
  `ConversationServerToken` has no `Codable` and prints as a placeholder, the reducer gets only the name of the source,
  and the form drops the token after the call and when it closes.
  Do not add an introspection node, a draft store or a log line that takes the request.
- **On the LAN a token takes the robot's WebRTC data channel** (`EncryptedConversationLink`),
  because the app's own socket there is plain `ws://`.
  With no such channel (a daemon before 1.10.0, or it does not open in 8 s) the form asks before it sends.
  A running camera lends its channel: a second session would stop its audio.
- **The app does not tell the address of a server**, so Refresh of a server asks for the address again.

**The personalities are the robot's, and the editor writes them there** (`Conversation/Personas/`).
`personalities.all` lists every personality in full, `personalities.save` writes one and `personalities.delete` removes it.
The app keeps the ones it ships read-only, so a change to one of them is saved under a new name:
the list opens such a row as a copy, `<name>_copy`.
A copy sends the source profile's `tools_text`, including an empty list.
An edit omits this key to preserve the profile's tools.
Every change is followed by a read of the robot, and no change waits on this device for a robot that is away.
**The app reads a profile only when it applies one**, so a change to the personality in use is applied
with `force`, which is the one thing `force` does; a new personality is applied as a plain switch.
The one thing on this device is `PersonaDraftStore`: a new personality closed unsaved, one record,
out of the iCloud mirror's key list.
The disc beside each row is `PersonaAvatarDisc`: the avatar this device keeps, or `MonogramDisc`, which `HFAvatar` draws too.
`personalities.avatar` is not called, so the robot never gets an avatar.

**Generate writes a new personality through Pollen's Space, and it sends no token** (`PersonaGenerationModel`).
The Space reads no `Authorization` on any route and is public (revision 8b118c2, `GET /api/queue` answered without one),
so the account's `write-repos manage-repos` token stays on this device.
The sign-in it asks for is Pollen's own condition for the feature, not something the Space checks;
removing it is one closure in `PersonaListScreen.generation()`.

- **The sign-in is a sheet over the editor, never a push.**
  A push fires the editor's `onDisappear`, which keeps the draft and abandons the generation as if the editor had closed.
  The root's account sheet cannot be used either, because the editor is in a sheet already.
- **The text and the avatar have two lives.** The text fills the draft in seconds; a failure leaves the draft alone.
  The avatar takes about a minute, so its draw is an unstructured task that holds the model until the Space answers,
  and it goes to whatever `saved(as:robot:)` named by then — after the editor closed, too.
  `abandon()` stops a late text from starting an avatar and lets a late avatar land for nobody.
- **The client discards the Space's gallery copy as soon as the image is here** (`StickerSpaceClient.drawAvatar`),
  so a superseded or abandoned avatar leaves the public gallery the same way a kept one does.
- **The agreement is versioned** (`PersonaGenerationConsent.version`), like `AppModerationStore.noticeVersion`.
  Bump it when the notice comes to say something materially new.
- **The avatar is this device's, keyed by the robot and the personality** (`PersonaAvatarStore`, Application Support,
  `JSONCodec.stored`, schema 1, not in the iCloud mirror).
  The list reads avatars for visible personalities.
  Hidden personalities keep their avatars.
  The robot does not list a hidden personality, so the list cannot tell it from a deleted one,
  and the avatar of a personality that another client deleted stays on this device.
  A successful deletion removes the avatar and prevents a late draw from restoring it.
- **The previews hand in a generation model parked in a state** (`PersonaGenerationModel.preview`),
  and the avatar in them is drawn in code (`PersonaAvatarDisc.previewPNG`).
  `PersonaEditorModel.preview` gives every new personality a signed-in, agreed section,
  because that is what the app shows after the first use.

**`conversation.say` is not text-to-speech and the copy may not imply it is.** The app
injects the text as a user message and answers it; the words are never read out and never
return as a transcript line. The control is "Type to Reachy", and the client appends its
own `.typed` row — a kind of its own, because a `.spoken(.user)` row would be the one
entry in the record claiming to be a recording of something nobody said.

## Asking for a rating

`Review/ReviewPromptPlan.swift`, `Review/ReviewPrompt.swift` and `Settings/RateAppSection.swift`.
Two ways to the App Store's review sheet:
the system prompt, asked for when the reader settles on the Settings tab,
and a row on that tab that is always there.

- **`requestReview` reports nothing, and the policy is shaped by that.**
  No result, no callback:
  the app cannot tell whether a prompt appeared, was dismissed, or ended in a rating,
  and StoreKit decides on its own whether to show one at all —
  at most three times in 365 days per device, and after a rating only for a new version a year later.
  So "ask less often after a refusal" can only be "ask less often after every request".
  The visits skipped between requests grow 1, 3, 5, 8, 13 …,
  which puts them on visits 1, 3, 7, 13, 22, 36.
- **Two gates on top, both from Apple's sample: once per `CFBundleShortVersionString`, and thirty days apart.**
  The second is not decoration.
  A reader who opens Settings daily would spend the system's three showings in a week on the visit schedule alone,
  and every request after that would be ignored, silently, for the rest of the year.
  A request that falls due behind a shut gate is owed rather than skipped: the first visit after it opens asks.
- **A visit is a change of tab; the prompt waits two seconds on it.**
  `reviewPrompt(tab:)` hangs on `ReachyTabShell`, the one place that sees the selection change,
  and counts arriving on Settings — not coming back to the app with Settings already showing.
  Nor a reconnect with Settings showing: the root rebuilds the shell on every connect,
  and the new one starts on the tab the router still holds.
  It used `onChange(of:initial: true)`, so each rebuild counted a visit and started the dwell again;
  `ReviewPromptArrival` now counts only a change of tab inside one shell.
  The two-second dwell is Apple's own, and it restarts on the scene phase,
  so a prompt is never timed across a trip to the background and shown the moment the app returns.
  The Settings tab exists only once a robot has answered,
  so the prompt can never be the first thing a new install shows —
  it can still come in the first session, straight after a first connection, and that is the intent.
- **The state is `UserDefaults.standard`, not the App Group and not the iCloud mirror.**
  The system's quota is per device; a count synced from another device is a count of something this one never spent.
- **A development build shows the prompt on every request, and TestFlight never does.**
  So nothing but a release build says how often anybody really sees it.
  `reachyPreviewMode` suppresses it — which covers snapshots, the storybook and `--reachy-smoke` —
  and `Apps/Maestro/sim-daemon.yaml` passes `--reachy-no-review-prompt`,
  because it taps Settings and the sheet would cover the tab bar its next step taps.
- **The row opens the product page with `action=write-review`.**
  One app record serves iOS and macOS (`docs/release.md`);
  on a Mac the link takes the `macappstore` scheme, since the web page would open in a browser.

## Keeping the display on

`ScreenAwake.swift` holds the hub and the `keepsScreenAwake(_:hub:)` modifier.

- **One hub writes the system setting, and a surface only claims it.**
  The idle timer is a process global.
  Two surfaces that each wrote it would let the second one's disappearance switch off the first one's claim.
  The hub has `HeadphoneTeleop`'s shape:
  the first claim switches the display on, and the last release gives it back.
- **A claim lives while its surface is in front.**
  The modifier holds one only while `isActive` is true, the scene is `.active` and `reachyPreviewMode` is off.
  So no preview and no snapshot changes the setting of the simulator it runs on.
- **Eight surfaces hold a claim:**
  the conversation while it is live, the camera while it streams, the Controller screen while the robot is awake,
  the two update surfaces while a job runs, the two setup flows for as long as they are on screen,
  and the connect gate while the session reconnects after an update.
  The gate needs its own claim because the first reconnect attempt replaces the update screen.
  A call holds none of its own:
  with the picture in front the camera's claim covers it,
  and a call that continues behind another tab does not need the display.
- **An update claim follows `isMonitoring`, not `isBusy`.**
  An install that runs out of polling budget still shows `.installing`, and nothing changes that state again.
- **A claim sits on a whole page, not on a row of a `Form`.**
  A row that scrolls out of view cancels its task, and the claim with it.
  So `SettingsScreen` owns the update model and holds the claim, and `SystemUpdateCard` only draws the model.
- **macOS has no idle timer.**
  The hub starts a `ProcessInfo` activity with `.idleDisplaySleepDisabled` there, and ends it on the last release.
- **The TV app writes `isIdleTimerDisabled` itself**, in `TVDriveScreen`, because it does not link this target.
  It holds the setting only while the picture streams or the controls drive the robot,
  so a camera error over a sleeping robot does not keep the screen saver away.
- **No reference covers this, and none can.**
  The setting draws nothing.
  `ScreenAwakeTests` holds the hub's arithmetic and the modifier's gate.
  Whether the display stays on is a device check.

## The connection journal

`Diagnostics/` holds `RootIncidentFeed`, `CameraIncidentFeed`, `DiagnosticsScreen`, `IncidentJournalExport`,
`ConnectionIncidentCaption` and `AppVersion`.
The journal itself is `ConnectionJournal` in `ReachyKit`, and `Sources/ReachyKit/AGENTS.md` has its rules:
memory only, 50 incidents, and a scrub before the 300-character cap.
The screen is "About & diagnostics", pushed from Settings › Advanced.

- **Two pure reducers decide, and the root modifier only records.**
  `SessionIncidentFeed` reads a change of `RobotSession.phase`,
  and `CameraIncidentFeed` reads a change of `CameraSession.Phase`.
  `RootIncidentFeed` hangs off `ReachyRootView` and hands their reports to `ConnectionJournal.shared`.
  It is a modifier of its own, because `RootLifecycle` has no cyclomatic budget left.
- **The camera feed is a value with one flag, not a function of two phases.**
  `.connecting → .streaming` is a first connect or a recovery,
  and only a drop, a stall or a failure since the last stream makes it a recovery.
  A camera that goes away forgets the flag.
  A different camera starts from no phase at all,
  so a relay session replaced by the next one reports neither a redial nor a recovery.
- **Over the relay the feed watches the link's camera, and on the LAN the viewport's.**
  The viewport borrows the relay camera only while the camera is on screen,
  but that peer connection is the session, and it can stall on any tab.
  On the LAN the viewport drops its own camera when it goes off screen, and the feed reads that as no camera.
  So on the LAN a camera incident is recorded only while somebody looks at the camera.
  The first run on the LAN has a link of its own for its camera step,
  and the feed watches that link while `offersFirstRun` is true.
- **Each connect writes a note with the kind of link and the daemon version** (`SessionIncidentFeed.connectNote`).
  The journal outlives a session, and the export's header names only the session at the time of the export,
  so the note is what ties an earlier robot's incidents to that robot.
- **Nothing is recorded under `reachyPreviewMode`.**
  The journal is shared, so a snapshot run or the storybook would otherwise write into it.
  The previews hand the screen a journal of their own (`ConnectionJournal.preview`) at fixed times,
  with the time zone pinned to UTC and a fixed app version,
  because a reference that drew the real version would move at every release.
- **The export is a log, not copy.**
  It prints each kind's raw value (`link-degraded`) and UTC times,
  and its header names the app version, the daemon version and the kind of link.
  It names no address: the link is `lan`, `relay`, `simulator` or `none`,
  and every detail was scrubbed when the journal recorded it.
  The screen shows the kind of link for the same reason (`ConnectionLinkCaption.kind(for:)`),
  never the address that the Settings screen shows.
  Copy and Export share one text, and the file name takes `LogExport.stamp`.
- **No model.** The screen calls nothing, reports no failure and reads nothing back,
  so it does not meet the threshold above.
  `IncidentJournalExportTests` holds the text directly.
- **Not covered by any test:** `RootIncidentFeed` itself —
  the two `onChange` hooks, the choice between the link's camera and the viewport's, and the preview guard.
  Which phases a real drop walks through is a device check.
  The row on the Advanced screen moves every `Advanced —` reference.

## The robot's update over the relay

The LAN updates the robot through `/update/*`, and the relay through `start_update` on the data channel.
`SystemUpdateModel`, `SystemUpdateCard` and `DaemonUpdateScreen` are the same for both.
The session picks the transport, and `Sources/ReachyKit/AGENTS.md` has its rules.

- **The card is drawn for a Wireless over the relay**, although its status says `wireless_version: false`.
  `SettingsScreen` asks `supportsWirelessFeatures || canUpdateOverRelay`.
  Wi-Fi and maintenance stay LAN-only, so they keep the first test alone.
- **The pre-release switch is off over the relay**, and its footer says why.
  The relay sends stable releases only in this first version, so `PreReleaseToggle` reads
  `RobotSession.offersPreReleaseUpdates`, and its note names the relay before the 1.10 floor.
- **The gate keeps the relay link while the robot can update itself.**
  `RemoteLinkLifetime` keeps it for `.needsDaemonUpdate` when `canSelfUpdate` is true,
  because the update and the return both go over that link.
  A robot that needs the Flasher or the desktop app releases it, as before.
- **The gate's footer is a caption, and over the relay it can carry a link.**
  `SystemUpdateCaption.remedy(for:)` answers in three ways:
  the robot updates itself, a Wireless over the relay below 1.8.2 needs the Reachy Mini Flasher,
  and a Lite robot needs the desktop app over USB.
  Only the Flasher answer carries a page, and `DaemonUpdateScreen` draws it as a link under the sentence.
  That sentence names the same network first, because there the app updates the robot with no reset,
  and the Flasher resets it to its factory settings.
  The two other sentences did not change, so no reference of a LAN robot moves.
- **The model needs no relay branch.** Its default log is `RobotSession.updateLog(jobID:)`,
  and its default return is `reconnectAfterUpdate()`, and both choose the relay inside the session.
  `SystemUpdateModelTests+Relay.swift` drives the model through a relayed session with nothing stubbed in the model.
- **Previews:** `Settings — update over the relay`, `Daemon update — over the relay` and
  `Daemon update — needs the Flasher` (`PreviewRelayUpdateScenes.swift`).
  Their session holds `PreviewRelayUpdateClient`, which is inert.
- **A device check is the only proof of the whole path.**
  The update, the restart, the camera's probes and the return need a Wireless robot over the relay.

## Robots central no longer lists

`Remote/YourReachiesModel.swift`, `Remote/OfflineRobotsSection.swift`,
and `RelayRobotStore` in `ReachyKit/Model/RelayRobotRecord.swift`.
Central lists only the robots that are online, so a robot that is off had no row at all,
and an account whose robots were all off read "No Reachy online".
This device now remembers each robot central listed, and shows a remembered robot that central does not list
as a greyed-out row, "Offline · seen …".
Pollen's own app does the same; nothing of its code is used here (rule 1).

- **Identity is the hardware id, and a robot without one is not remembered** (rule 4).
  `RelayRobotRecord(listing:at:)` answers `nil` for it.
  The record is under a key of its own, `ReachyKit.relayRobots`, and not in `KnownRobotStore.knownRobotsKey`:
  `KnownRobot.address` is not optional, so an older build would read an address-less record there
  as a list that does not decode, and show no known robots at all.
- **The records are per Hugging Face account**, as one JSON object from account name to records.
  `YourReachiesModel` takes the account as a closure (`HFAccount.username`)
  and reads it before the request, so an answer is filed under the account that asked.
  An empty or absent name remembers nothing,
  because records filed under no name would appear for the next account that signs in.
- **The store is not mirrored to iCloud**, unlike the known robots.
  `lastSeen` changes on every listing, so a mirror would write to iCloud on every refresh,
  and the value carries the Hugging Face account name, which the mirrored list does not.
  `KnownRobots.persistedKeys` is not the mirror list, and the key is not in it either:
  that list is the one-time move into the App Group,
  and a key born after the move was never in `.standard` to be moved.
- **`lastSeen` moves on every listing**, and it subtracts `last_seen_age_seconds` from now,
  so it is the moment central last heard from the robot.
  The caption reads the model's own clock, which a preview fixes at `RelayRobotRecord.previewNow`.
- **A failed request shows no offline rows.** A failure says nothing about which robots are on,
  so `.failed` stays the failure and nothing else.
  A failed refresh over rows already on screen annotates them, as it always did,
  because `hasRobots` counts the offline rows too.
- **An offline row opens nothing.** Its one action is Forget, as a swipe and in the context menu,
  with no confirmation: the row comes back by itself when central lists the robot again.
  The section's footer carries the tips — power and Wi-Fi, the robot's own `reachy-mini-ap` network,
  and a robot linked to another account.
- **The empty state now means nothing online and nothing remembered**, and it carries the hint for Lite owners:
  a Lite robot never registers with central, and it is reached from Nearby.
  So the four references of `Your Reachies — none online` change, and that preview is the capture of the hint.
  A second preview of the same state would record the same image again.
- `Your Reachies — one offline` and `— all offline` are the two new captures.
  The row layout moved into `RelayRobotRowLayout` with the same modifiers in the same order,
  so the online rows are expected not to move.

## Changing the network over Bluetooth

`Recovery/BLEWiFiModel.swift` and `Recovery/BLEWiFiScreen.swift`.
The recovery console moves a robot that is already set up to another Wi-Fi network,
for a robot whose network changed and which the LAN therefore cannot reach.
The join is onboarding's `BLELink.join`, and no second path.
`docs/research/ble-provisioning.md` has what the robot does and what only a robot can check.

- **The console owns the model** (`BLEConsoleModel.wifi`), and the change screen is pushed inside the commands sheet.
  A model built in a destination closure is replaced on every update of the view the closure hangs off.
  So leaving the screen while the robot joins loses nothing, and coming back shows how the join ended.
- **The screen is a `navigationDestination(isPresented:)` on the sheet's form, not a link in the Network section.**
  The section is shown only while the console is unlocked, because the saved networks need the PIN session.
  When the robot ends the session, the section goes, and a link inside it would pop the screen
  on which the reader enters the code again.
- **The status is read once per PIN session** (`loadStatusIfNeeded`).
  The sheet's `.task(id: stage)` runs again when the pushed screen pops,
  and a second read would replace the joined address with the characteristic's, which can lag by 10 s.
  A script clears the flag, because a script can change the network.
- **A session the robot ended asks for the code, never for a new password.**
  `BLELink.note` drops the local PIN mirror on `ERROR: Not connected`,
  the model calls `onSessionEnded`, and the console goes back to the locked stage.
  The change screen then shows the code field above the network the reader chose, and keeps the password.
  Before each command the model checks the mirror, so it does not send what the robot would refuse.
- **`Phase.failed` and `Phase.refused` are two outcomes, and only the first offers the way back.**
  `failed` means the robot tried the network and is on its own hotspot now, with the network removed.
  `refused` means the robot never tried, so it is still on the network it was on.
  Each needs the robot's word: a reason or its hotspot for `failed`, its own refusal for `refused`.
  Without it, the phase is `unconfirmed`: the Bluetooth link failed after the password went out,
  and the robot can be on either network. That phase offers no way back and claims nothing.
- **The mode's words are `WiFiModeCaption`**, shared with `WiFiSettingsModel.modeText`,
  so the console and Settings say the same mode the same way.
- **`NetworkCredentialsFields.hasScanned`** names the button "Scan for networks" until the first scan.
  It defaults to true, so the onboarding and Settings references did not move.
- **The previews are in `RecoveryPreviews.swift`**, under "Wi-Fi over Bluetooth":
  the status, the status after a failed join, the change screen with a saved network and with a typed name,
  the code needed again, joining, joined, the failure with the way back, a refusal, and an unconfirmed join.
  `Recovery commands — unlocked` moves with them, because the Network section is in the unlocked sheet now.

## Updating a factory robot during setup

`Onboarding/OnboardingUpdateModel.swift` and `Onboarding/OnboardingUpdateStep.swift`.
A robot from the factory can run daemon 1.8.x, which is below this app's floor,
so the connect gate refuses it once onboarding has put it on a network.
The update step comes straight after the join, because the robot downloads the update itself.
`docs/research/ble-provisioning.md` has what the robot answers and what only a robot can check.

- **The states are `SystemUpdateModel.State`, and the row is `SystemUpdateCaption`'s.**
  So Settings, the update gate and onboarding say the same thing about the same state,
  and `Purpose` is `.required` for a robot below the floor.
  The two failure sentences the step shares with the settings model are
  `SystemUpdateModel.reportedFailure` and `stillReports(_:)`.
  The step's own words are the explanation above the row and nothing else.
- **The version the network reads is the end of the update, never a Bluetooth reply.**
  The new daemon restarts the Bluetooth service, so the link drops.
  `confirm` reads the version with `RobotConnection.handshake()`,
  through the `Probe` closure that a test replaces,
  at the address of the join and then at `reachy-mini.local`, and it passes over another robot's hardware id,
  and over a daemon with no hardware id when the link read one.
  It compares releases after the daemon's own semver conversion (`isSameRelease`),
  because `UPDATE_CHECK` says `1.15.1-rc.1` where the handshake says `1.15.1rc1`.
  When Bluetooth saw the daemon go (three gone readings in a row), the same version is final;
  when the link dropped first, the step waits out the rest of the install budget and then the confirmation budget.
  After an install, "Try again" asks the network again (`checkOrConfirm`), not the dropped link.
- **The model runs its work in a task it keeps**, so `OnboardingModel.cancel()` and `finish()` stop a poll
  that would otherwise go on against a flow that is gone.
  A cancelled step keeps its state.
  The sheet refuses a swipe while the step works, because a swipe skips `cancel()`.
  `install()` sets `.installing` before its task starts, so a second tap sends no second `UPDATE_START`.
  Three errors in a row from a robot that still answers end the follow with the robot's words.
- **`OnboardingModel.swift` is near the file length limit**,
  so its read-only properties moved to `OnboardingModel+Link.swift` to make room for the step.
  The properties the flow writes (`step`, `update`) stay in the main file, because only that file may write them.
- **A Bluetooth service with no update commands, and a robot up to date and new enough, never see the step.**
  That is why every flow test from before the step still ends on the handoff:
  `StubBLETransport` echoes `UPDATE_CHECK` unless a test scripts it.
- **The previews are in `OnboardingPreviews.swift`**, under "Update":
  available, required, in progress, done and failed.
  No reference from before the step moves, because the step is a new case of `Step`.
  The shared caption says that an install can take several minutes, and it names no time,
  because a real update takes 10 to 20 minutes (`docs/research/ble-provisioning.md`).
  The step's explanation does not repeat a time, so the screen does not say two different ones.
  The joined screen does not say that Bluetooth is no longer needed, because the update step uses it.

# ADR 0006: Hosting JS apps — a narrow token, a page of its own, and the robot handed over

- Status: Accepted and built, for version 0.9.0 —
  **no part of it has run on a robot yet**,
  and the questions marked **Open** are listed under **What a run on a robot has to answer**
- Date: 2026-10-01
- Amended: 2027-01-01, when the web apps left the `DEBUG` prototype for the Apps tab
- Issue: #159, closed on 2026-10-02 with the run on a robot still to do;
  **What a run on a robot has to answer** below is the tracker from here on

## Context

On 2026-09-30 Pollen made JS apps the default path for Reachy Mini apps
([From Python to JavaScript](https://pollen-robotics.com/reachy-mini/blog/from-python-to-js/)).
A JS app is a web page served from a Hugging Face Space,
and it opens its own WebRTC session to the robot through central.
Python apps "are not going away",
but they are installed through the desktop app and sit behind a filter.
Pollen's mobile app hosts JS apps and nothing else,
and it moved teleop and the camera into one of them, Telepresence.

Our Apps tab lists the Python catalogue only —
the daemon's own over the LAN, and the Hub's over the relay since #158 —
which is the half Pollen stopped promoting.

### What hosting means upstream

Read as a specification (project rule 1) from
`pollen-robotics/reachy_mini_mobile_app@1eeef20b` and `pollen-robotics/reachy_mini@551679dd`:

- **The catalogue** is `GET https://pollen-robotics-reachy-mini-api.hf.space/api/js-apps`,
  public, uncredentialed, `max-age=60`, already moderated:
  every entry it returns is `mobile_visible` and not blocked.
  Measured on 2026-10-01: 69 apps out of 91 moderated, 62 `static` and 7 `docker`,
  two of them official.
- **The address** is the Space's runtime host —
  `<slug>.static.hf.space` for a static Space, `<slug>.hf.space` otherwise,
  the slug being the repository id lower-cased with `_` and `/` turned into `-` —
  with `embedded=1` and a theme in the query,
  and the credentials in the **fragment**:
  base64 of a JSON object, percent-encoded (`buildEmbedUrl.ts`).
- **The credentials** carry the user's Hugging Face token, the user name,
  the robot's central peer id and hardware id, the signalling URL and the theme.
  The page's SDK reads them, wipes the fragment,
  and keeps the token in `sessionStorage` (`ts/host/src/embed/index.ts`).
- **Protocol v1** is `postMessage` between page and host,
  every message carrying `source: "reachy-mini"` and `version: 1`.
  No message carries a secret; the token travels in the fragment alone.
- **The hand-over**: the mobile app releases its own session before showing the app
  and takes it back afterwards, without waking the robot.
  Central admits one session per robot,
  and the daemon refuses a second central session.

## Decisions

### 1. A web app gets a token for `openid profile`, minted for it, held in memory

**Upstream hands every app the account's whole token**:
`openid profile read-repos write-repos manage-repos inference-api` (`oauthLoopback.ts`).
Ours asks for the same five (`HFOAuthConfiguration.reachyMiniScopes`),
so following upstream would give a page from a stranger's Space
the power to rewrite or delete every repository its reader owns —
and the SDK leaves that token in `sessionStorage`, where any script on the page can read it,
as Pollen's own cameraman app does.

**Central needs `openid profile` and nothing more.**
A standalone Space mints exactly that for its own sign-in,
and central validates a token by asking the Hub who it belongs to (`whoami-v2`).

So hosting uses a **second authorization of the same OAuth client**,
for `openid profile` alone (`HFOAuthConfiguration.reachyMiniWebApps`).
The token lives in an `InMemoryHFTokenStore` owned by whatever asked for it —
never the Keychain beside the account's —
and the web view runs on a non-persistent data store,
so the copy the page keeps dies with the page.
Safari's session makes the second authorization a consent, not a password.

Apps whose card declares more (`hf_oauth_scopes`) are not hosted:
four did on 2026-10-01, among them `marionette-js`, which asks for `write-repos` and `manage-repos`.
They are listed as needing more access than this app gives a web page,
with a way to open them on Hugging Face instead.

This changes an invariant `AppSettingsScreen` states —
that this app never holds a Hugging Face credential in a web view.
It now never holds **the account's** credential in one.

- Considered and not taken: **narrowing through the refresh grant**
  (RFC 6749 §6 allows a refresh request to ask for fewer scopes),
  which would spare the second consent.
  The Hub rotates refresh tokens,
  so spending the account's own for a narrow one risks knocking the account into `needsReauth` —
  the race `HFAccount.renewal` exists to prevent.
- Considered and rejected: **the account's own token, as upstream does.**
- **Open:** that central accepts a token issued to this client for `openid profile`.
  Expected, since it validates by `whoami-v2`, and **not measured**: step 1 below is the measurement.
  If central refuses it, no web app opens.
  The refusal comes before anything is lent, so the reader gets an alert and keeps the connection.
- **The narrow account lives as long as the app runs, and no longer than the account it stands beside**
  (`JSAppHandover`, added 2027-01-01).
  Signing out, or into another account, closes an open web app and forgets the narrow sign-in.
  A browser that is signed in to another account is refused:
  that account may not see this robot, and the page would get a name that this app never showed.

### 2. Two catalogues with two different reaches, on one tab

A JS app needs a Hugging Face account, central, and the robot's relay switched on.
A session over the LAN does not stop it running —
the page reaches the robot through central whatever path this app is on —
but a robot that is not linked to the reader's account, or whose relay is off, cannot run one at all.

The Apps tab gains a second section, **Web apps**, beside the robot's own.
It is never hidden:
when one of the three conditions is missing it says which,
because a section that appears and disappears with the relay
reads as a store that lost its apps.
The robot is found on central by hardware id, never by name or address (project rule 4).

**As built** (`JSAppsAccess`, 2027-01-01).
A card at the top of the section shows the three conditions and one action, the first step that is missing:
sign in, link the robot, or check its Wi-Fi.
The list stays under the card, and its Open buttons are off until the card is gone.
A reading that the robot did not give counts as unknown, and it stops nothing:
the open itself then says what went wrong.
A session over the relay is the proof of the last two conditions.
A robot with no hardware id, or with no relay, gets the card with no action, because there is none.
The section is there for a robot too old for a store over the relay as well.

### 3. The robot is handed over, and taken back only once the page has let go

Central admits one session per robot (`robot_busy`),
and the daemon refuses a second central session (`robot_busy_local`, `robot_busy`).

- **Over the relay** this app's session is ended before the page loads,
  and dialled again once central lists the robot free.
- **Over the LAN** there is no central session of ours to end.
- **Closing is never a swipe.**
  The host posts `host:leaving`; the page puts the robot to sleep, stops its session and answers `embed:left`;
  the host tears the page down then, or after 9.5 s,
  the reference host's own bound (`useHostBridge.ts`).
  A page that never reached the robot is let go at once.
- **The shell stays up while the robot is lent** (built 2027-01-01).
  The prototype reconnected through the connect gate, visibly,
  and how long that takes on a robot was to decide whether a phase of its own is worth its cost.
  It was built without that number:
  the gate is a full-screen change on every app closed, and under it `CandidateSweep` dials the lent robot.
  `RobotSession.ConnectionPhase.lent` keeps the identity and no client.
  Every way in refuses a lent robot, and the sweep starts from `.idle` alone.
  `takeBack(using:)` is the one way back.
  The phase stays `.lent` until that attempt ends,
  so a success goes straight to `.connected` and a failure shows the gate with its reason.
- **The visit is one reducer, `JSAppVisit.update(_:_:)`** (built 2027-01-01).
  Taps, answers, page messages, deadlines and interruptions are events,
  and the work they start is effects that carry a ticket.
  An answer with an old ticket changes nothing.
  `JSAppVisitWalkTests` walks every order of events over the real function, over the relay and over the LAN,
  about 5,000 states each.
  Its rules: the robot is never dialled while a page is up;
  a visit that ended owes nobody the robot;
  every wait has work that ends it;
  a page that can hold the robot is asked to leave before it is torn down;
  and a late answer changes nothing.
  Fourteen deliberate faults in the reducer were each caught by the walk.
  The walk assumes its own model of the world, and it sees neither the tasks nor central nor a robot.
- **A failure shows after the robot is back.**
  A page that says nothing new for 60 s, or that fails, is asked to leave,
  this app connects again, and then the cover offers **Try again**.
  The 60 s start again at each step, because a Space that slept builds its container first.
  The system stops this app's clocks in the background, so a deadline that passes there starts again.
- **Answered from the daemon's source, and not yet on a robot**
  (`reachy_mini` 1.11.0: `daemon/robot_app_lock.py`, `media/central_signaling_relay.py`, `apps/manager.py`).
  - `robot_app_lock` serialises two things and only two: central sessions and local Python apps.
    A LAN client takes no part in it, the camera's WebRTC session included,
    so the page's central session is admitted beside a LAN camera,
    and `webrtcsink` gives each consumer a session of its own.
    Whether the robot's CM4 encodes two streams at once is what a robot adds.
  - The gate underneath the page **does** reconnect over the LAN when the robot is on the same Wi-Fi:
    `CandidateSweep` starts dialling the moment `ConnectionScreen` appears,
    and the daemon admits it for the same reason.
    That settled it for the shipping phase,
    which keeps the sweep from dialling while the robot is lent.
  - While a Python app runs, central admits the page as a **control-only** session:
    it drives the robot over the data channel, takes no lock, and the app keeps the slot.
    The other way round depends on the door.
    `POST /api/apps/start-app/{name}`, which this app's LAN Apps tab calls, evicts the page with `endSession`;
    `apps.start` over the data channel keeps the session that asked;
    and the startup app's no-evict start is refused while the page holds the slot.
- **So the host asks before it opens a page over a running Python app** (added 2026-11-30).
  The app and the page would both send the motors commands,
  and nothing on the robot puts the two in order.
  `JSAppVisit.Check` is built from a reading of the robot taken at the tap (`RobotSession.appForHandover()`):
  - nothing holds the robot, or the app finished or crashed: the page opens at once;
  - an app runs, starts, or is in a state the daemon has not named before:
    the reader sees the app's name and chooses **Stop it and open** or **Cancel**;
  - an app is already stopping: the host waits for it and asks nothing,
    because the daemon refuses a second stop with 400.

  The stop is the session's own, `RobotSession.stopRunningAppAndWait(stopping:)`,
  which is `releaseRunningApp()`'s stop and wait with the refusal thrown rather than filed on `robotError`.
  It stops only the app the reader agreed to stop, and the page waits for the session's parking after it.
  It runs while this app's own session is still up, before the relay is handed over.
  The page opens only once the daemon stops naming the app.
  A refused stop, or a wait that runs out at `appStopTimeout`, keeps the page shut, and an alert says why.
  The copy is `JSAppOpenPrompt`, held by a test, because a dialog captures as nothing.
- **The hand-over has fifteen seconds.**
  A session ended on purpose frees the slot with `expect_handoff`,
  and the daemon then waits `IDLE_RESET_HANDOFF_GRACE_S`, 15 s, before putting the robot to sleep —
  1.5 s after a drop.
  The page's session taking the slot cancels it.
  The host spends that window waiting for central to list the robot free (up to 20 s),
  loading the page, and letting the page set up its own WebRTC session,
  so a slow hand-over shows as the robot going to sleep and the page waking it again.
  How much of the fifteen is left is a number step 2 reads off a robot.

### 4. Report, hide the author, and consent — for both catalogues

Upstream ships the three things App Review guideline 1.2 asks of user-generated content:
"Report this app" opens the Space's own report form (`?report=true`),
"Hide apps from {author}" is a local list,
and a versioned consent names third-party apps before the first one opens.
The kill switch is server-side, in the moderation the catalogue already applies.

All three had to come before web apps left the flag —
and the Python store owed the same three,
since it too lists Spaces written by strangers.
`JSApp.reportURL` is the link.

**The Python store has them now**, and the web apps inherit them rather than build them again.
`HubSpacePage` builds the page and report links for both catalogues;
`AppModerationStore` keeps the hidden authors and the version of the notice agreed to,
per device rather than per robot.
In the store, Discover is what is moderated —
the notice stands in front of it on the first visit,
and a hidden author's cards leave it —
while Installed is left alone, because hiding there would strand an app on the robot
with no page to remove it from.
Report is on every page with a Space id.
What web apps add is **a second version of the notice**, `AppModerationStore.Notice.webApps` (2):
their notice has to say that the page receives a Hugging Face sign-in,
which the Python store's does not.

- **Decided 2026-11-30: one record, and each notice says everything the earlier ones say.**
  The web apps' notice names both lists, says what Discover's says, and adds the sign-in.
  So the store keeps one number, the latest version agreed to,
  and an agreement to version 2 covers Discover.
  An agreement never lowers the record:
  agreeing to Discover's notice afterwards does not make the web apps ask again.
- **Discover still asks for version 1.**
  A build that lists no web apps does not ask its readers to agree again
  to a sentence about a feature they cannot reach.
  A reader who agreed to version 1 meets version 2 in front of the web apps, and only there.
  If the shipped Apps tab shows one notice for both lists, Discover asks for version 2 as well,
  and every reader sees it again; the one number serves either layout.
- **The list applies all three** (`JSAppsModel`, `JSAppDetailSheet`).
  The notice stands in front of the whole section, and no row reaches the screen before the agreement.
  Each row's menu and each app's page offer Report and Hide through `AppModerationActions(app:moderation:)`.
  A web app is never installed, so the Python store's refusal for an installed row does not apply,
  and Hide is offered for every app with an author.
  The hidden authors are one list for both catalogues,
  because an author is a Hub user name and the same person in both.
- **Each app is agreed to on its own** (added 2027-01-01, for guideline 4.7.3).
  An app's first open goes through its page, which lists what the app gets;
  **Open** there is the agreement, kept for that app and that account.
  Later the row's own button opens the app directly.

### 5. The page is loaded on its own in a `WKWebView`, not in an iframe of ours

There is no page of ours to put an iframe in,
and the SDK already handles a page loaded on its own:
seeing `window.parent === window`, it resolves its credentials from the fragment at once
rather than waiting for `host:init`,
and posts its protocol to its own window (`awaitHostInit`, `postToHost`).
A script injected at document start listens there
and forwards `embed:*` to a script message handler (`JSAppHostBridge`);
host messages go back through `evaluateJavaScript("window.postMessage(…)")`.

**Measured on 2026-10-01, on macOS, against the live Hello World Space**
with made-up credentials (`JSAppHostLiveTests`):
`embed:ready`, then `embed:app-state` `connecting`/`link`, two `embed:debug`,
then a fatal `embed:error` reading `Error: HTTP 401` — the Hub refusing the made-up token,
which is as far as such a run can go.
So the page booted from the fragment with no `host:init`,
its messages reached Swift through the bridge,
and `window.location.hash` no longer held the credentials afterwards.

**The same on iOS, measured on 2026-10-02** in an iPhone 17 Pro simulator on iOS 27.0.
The test now compiles wherever WebKit does,
and `xcodebuild test` reaches the iOS half that `swift test` cannot (its doc comment has the line).
It passed in 11 s:
`embed:ready`, the page moving on without `host:init`, and the fragment wiped.

- **A non-persistent data store**, so nothing one app stored is there for the next.
- **The Space's origin and nothing else** for the page itself;
  every other link, and every `window.open`, goes to the system browser.
- **The microphone may be asked for, from the app's origin; the camera never.**
  Telepresence speaks through the phone's microphone.
  This app's camera usage string promises it never records with the phone's camera,
  and a page does not get to break that for it.
- **The same code on macOS**, whose sandbox already carries `network.client` and `device.audio-input`.
- Pollen's save-file bridge exists for Android, which has no `navigator.share`;
  it is not built here.

## Where it is

Apps → **Web apps**, on iPhone, iPad and Mac.

- `Sources/ReachyKit/JSApps/` — `JSApp`, `JSAppCatalogue`, `JSAppEmbed`, `JSAppHostProtocol`: pure.
- `Sources/ReachyKit/Session/RobotSession+Lending.swift` — the phase, the loan and the way back.
- `Sources/HuggingFaceAuth/HFOAuth.swift` — `HFOAuthConfiguration.reachyMiniWebApps`.
- `Sources/ReachyUI/JSApps/` — `JSAppVisit` decides, `JSAppVisitHost` runs the effects,
  `JSAppHandover` is the work itself, and `RootJSApps` mounts the cover on the root, above the gate and the shell.
  `JSAppsModel` and `JSAppsList` are the section, and `JSAppDetailSheet` is an app's page.
- `JSAppHostLiveTests` loads a real Space in a real `WKWebView` with made-up credentials
  and checks that the page boots from the fragment and that its messages reach Swift.
  It is gated on `REACHY_JS_APP_LIVE`, the way `SimulatorIntegrationTests` is gated on `REACHY_SIM_HOST`.

The prototype screen under Settings → Advanced is gone.
The section itself says which condition is missing, and an open says which step failed.

### What a run on a robot has to answer

1. Open any web app.
   An open that gets past its row's spinner means that central accepted the narrow token
   and listed this robot through it (decision 1).
2. Over the relay, open **Reachy Mini Hello World** (`tfrere/reachy-mini-sdkjs-demo-static`, static, no
   microphone, no camera): the page reaches `live`, the antennas move,
   **Close** brings `embed:left` inside 9.5 s with the robot asleep,
   and this app reconnects with the shell still up — read how long the two closing steps take.
3. Over the LAN with the camera streaming, the same app: does the page get its session (decision 3's open question)?
4. **Telepresence** (`pollen-robotics/telepresence`, docker): the microphone prompt, and audio through the robot.
5. Steps 2 and 4 on a Mac.
6. With a Python app running, open Hello World:
   the question names the app, **Stop it and open** stops it,
   and the page opens only after the daemon stops naming the app (decision 3).
   Read how long the stop takes, over the LAN and over the relay,
   and whether the parking after the app — the daemon's reset, or this session's sleep or zero pose —
   runs into the page's own wake-up.

Safari's Web Inspector attaches to the page in `DEBUG` builds.

**What a simulator can stand in for, checked on 2026-10-02.**
`mise run sim-daemon` registers on central by itself when the Mac holds a Hugging Face token
(`huggingface_hub.get_token()`):
it logged `Remote access enabled as 'reachy_mini'` twenty seconds after it started.
So the first half of step 1 runs against it —
central answering the narrow token with a listing rather than a refusal is decision 1's measurement,
and with the simulated robot online that listing should not be empty.
What no script can supply is the consent itself, given in the browser by the account's owner.
Steps 2 and 3 cannot use it.
A simulated daemon has no hardware id —
`utils/hardware_id.py` derives one from the Pollen audio board's USB serial and omits it without one —
so central lists it without an id,
and the host, which finds and hands over a robot by hardware id alone (project rule 4),
neither finds it nor releases it.
Step 3's question is answered from source under decision 3; a robot only confirms it.
Step 4 needs the robot's own microphone and speaker.

## Consequences

- Every state of the section, of an app's page and of the cover around a page has a preview
  (`JSAppsPreviews`, `JSAppVisitPreviews`).
  `.live` has none and cannot have one: a web view renders nothing headless.
  The question before an open is a dialog, which captures as nothing, so a test holds its words.
- The reader's Hugging Face name reaches a third party for the first time.
  `docs/privacy.md` says so, and the App Privacy answers change with it (`docs/release.md`).
- The daemon's own idle sleep is no longer hidden by this app's session while a robot is lent.
  If the hand-over takes longer than its 15 s, the robot goes to sleep and the page wakes it again.

## Notes for App Review (guidelines 4.7 and 1.2)

What the iOS and macOS versions' App Review Information says from version 0.9.0.
It lives here and not in `metadata/` until the release that ships it,
and not as a page of its own, because a new top-level `docs/*.md` becomes part of the public site.
Written on 2026-11-30 and completed on 2027-01-01, in this project's words.

What each part of the guidelines asks, as read on 2027-01-01, and where the answer is:

- **4.7, software not in the binary.**
  A web app is an HTML5 page on a Hugging Face Space,
  loaded in a `WKWebView` from Pollen's moderated catalogue (decision 5).
  The developer answers for what the app offers, so the three things of 1.2 apply to it too.
- **4.7.1, privacy and moderation.** Met.
  The notice, Report, Hide, and Pollen's server-side kill switch (decision 4);
  a non-persistent data store and a token held in memory (decisions 1 and 5).
- **4.7.2, no native APIs.** Met.
  The bridge carries protocol v1's status messages and nothing else.
  The save-file bridge is not built, and the camera is never offered.
- **4.7.3, consent to share data "in each instance".** Met, as this project reads it:
  one agreement for each app and each account, on the page that lists what the app gets,
  besides the notice and the sign-in in the browser.
  A stricter reading would ask at every open.
- **4.7.4, an index with metadata and universal links.** **Partly met.**
  The Web apps list is the index.
  Each app's metadata is its title, summary, author and likes, with a link to its Space.
  The links lead to the Hub and not into this app: the app has no universal links.
- **4.7.5, content past the age rating.** **Not met.**
  The guideline asks for a way to identify such software,
  and for a restriction by verified or declared age.
  The catalogue marks no app's age, so nothing here can restrict one.
  Pollen's moderation and the Hub's content policy are the only filter.
- **1.2, user-generated content.** Met.
  A filter (the moderated catalogue), a report
  (the Hub's own form, `HubSpacePage.reportURL`), a block (Hide, per author, on this device),
  an agreement before any of it is shown, and a contact: the support page.
- **5.1.2(i), personal data to third parties.** Met by the same page and notice as 4.7.3.

**If App Review objects to an app or to the list**, the smaller answers come first:
Pollen can block one app on its server, with no new version of this one.
Limiting the list to official apps takes one line, `JSAppsModel.visibleApps`.
Every row can also fall back to **View on Hugging Face**,
which is what an app that asks for more access does already.

Read the current text of the guidelines again before the submission.
The block below is plain text to paste, and it is under the limit of 4000 characters for each platform.

```text
WEB APPS (GUIDELINES 4.7 AND 1.2)

Hey Reachy can open web apps for the Reachy Mini robot. A web app is an HTML5 page that its author publishes as a Hugging Face Space. The app binary contains none of these pages. The app loads a page in a WKWebView, and the page reaches the robot through the relay service of Pollen Robotics.

HOW TO FIND THEM
1. Connect to a robot. Without one, open "Developer" on the connection screen and select "Start the simulator".
2. Open the Apps tab and select "Web apps".
3. Read the notice and select "Agree and continue". The list appears.
4. Select an app. Its page shows what the app gets, and it has "Report this app" and "Hide this author's apps".
To open an app, you need a Hugging Face account and a robot that is linked to it. Without them, a card at the top of the list says what is missing, and "Open" is not available.

MODERATION
The list comes from the catalogue of Pollen Robotics, which moderates it. When Pollen Robotics blocks an app, the catalogue no longer returns it.
"Report this app" opens the Hugging Face report form for that app. Hugging Face reviews the report under its content policy.
"Hide this author's apps" removes all apps by that author from the list on this device at once. "Hidden authors" shows them again.
Both items are also in the menu of each app in the list: touch and hold on iPhone and iPad, Control-click on Mac.

CONSENT AND DATA
The notice says that other people publish these apps, what the apps control, and that a web app receives a Hugging Face sign-in with the user name and profile.
Before the first open of each app, its page lists what that app gets. The user selects "Open" there to agree. The agreement is for that app and that account only.
The sign-in is for web apps only. It has the scopes "openid" and "profile", so it cannot change the account. The app keeps it in memory and never stores it.
The microphone is available only after the user allows it in a prompt, and only to the page itself. A page never gets the camera of the iPhone, iPad or Mac.
The app gives no native API to the page. The bridge between them carries only status messages: loading, connecting, connected, closing and error.
Each page has its own web data store, which keeps nothing after the page closes. Links to other addresses open in the default browser.

THE ROBOT
If an app already runs on the robot, Hey Reachy asks before it opens a web app: "Stop it and open" or "Cancel". When the user closes a web app, the page puts the robot to sleep, and Hey Reachy connects to the robot again.

Contact: https://alexey1312.github.io/reachy-mini-swift/support.html
```

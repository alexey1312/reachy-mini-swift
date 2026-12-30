# ReachyMedia

The WebRTC session to the robot (`CameraSession` + its adapters), and since #78 the system-call
framing over it (`RobotCallController` + `CallLifecycle` + `MediaAudioSession`). Depends on
`ReachyKit` and a WebRTC binary framework, nothing else.

- **Linked by `ReachyUI` and the TV app (`Apps/ReachyTV`) only, and `ReachyWidgetUI` must never gain the edge.**
  A widget process woken for a moment to draw two lines of text cannot afford to load a media stack —
  `Package.swift` states it beside the dependency list. That is also why `MicrophonePermission`
  lives here rather than in `ReachyKit` (the widget links ReachyKit, and AVFoundation is the same
  argument one framework smaller), and why `CallRobotIntent` lives in the app target rather than
  anywhere the appex links.

## Two builds of WebRTC, one per platform pair

stasel/WebRTC serves iOS and macOS,
and LiveKit's `webrtc-xcframework` serves tvOS and visionOS,
for which stasel ships no slice.
`Package.swift` picks one per platform with `.when(platforms:)`.

- **LiveKit's symbols carry an `LK` prefix**, on classes, protocols, enums and the SSL functions alike,
  because it builds with `RTC_OBJC_TYPE_PREFIX` set.
  `WebRTCNames.swift` maps each name this target spells back to the unprefixed one,
  so a new WebRTC type used here needs a line there too, or tvOS and visionOS stop compiling.
  An enum that is only inferred needs none: Swift strips the prefix from its cases.
- **Each file that imports WebRTC forks the import on the platform**, the same condition as `Package.swift`.
- **visionOS has its own renderer**, `SampleBufferVideoView`.
  LiveKit's visionOS slice has no `RTCMTLVideoView`,
  and its `RTCEAGLVideoView` needs OpenGL ES, which visionOS does not have.
  It enqueues each frame on an `AVSampleBufferDisplayLayer` for immediate display:
  a VideoToolbox buffer as it is, anything else through I420 into a pooled NV12 buffer.
  It applies no rotation, because the robot sends upright frames.
  tvOS draws with LiveKit's `RTCMTLVideoView`, like iOS.
- **The version pin is `exact:`.** LiveKit numbers releases by Chromium milestone and build,
  and its tag `150.7871.03` is not semver, so SwiftPM reads it as `150.7871.3`.
- **Nothing in CI compiles tvOS or visionOS.** The five macOS slots are spent;
  `xcodebuild -scheme ReachyMedia -destination 'generic/platform=visionOS Simulator' build`
  is the local check.

## The call framing (#78)

LiveCommunicationKit presents the two-way session as a system call — Recents, Lock Screen,
Dynamic Island. **System call UI only**: `CameraSession` keeps doing the media work, and the
integration is three types with one direction of trust:

- `CallLifecycle` is a pure reducer holding **every decision** — when a call starts (the user
  unmutes; passive viewing is never a call), what mute means inside one (an ordinary in-call mute,
  never an ending), and what each ending owes. The invariant every path holds: the microphone is
  live only while a call is active — with one deliberate exception: **a start the system refused
  opens the bare microphone anyway** (`startFailed`). The framing is garnish and the mic is the
  meal; this shipped the other way once, and a refused start read as a dead button.
  `CallLifecycleTests` is the whole table; change the reducer and the test in the same commit or
  not at all.
- **Each answer names the start it belongs to** (`CallLifecycle.attempt`).
  The permission prompt, the system's start and its end all answer later,
  and a manager reset or a changed robot can end the start before that.
  An answer to an old start used to open the microphone or close the call of the next one.
  The controller knows a conversation by its uuid, and one that it does not hold is `unknownAttempt`:
  its start is refused, and its end is fulfilled so that the system can close it.
  A mute during a start gives the start up.
- **The last call of `setMicEnabled(_:)` decides, not the last permission answer**,
  so a mute that came first holds.
- `CallMicrophoneWalkTests` walks the reducer through each order of taps, answers and robot changes.
  Its `World` is written by hand from the controller, the session and the viewport:
  when one of those changes, change `World` too, or the walk tests code that is gone.
- `RobotCallController` is the thin adapter over `ConversationManager`, **untested by design** the
  way `WebRTCDataChannel` is: the framework only stands up on a device. Its `ConversationManager`
  is created when the first robot connects (`robotChanged` with a non-nil id) — early per Apple's
  guidance, because creating it inside the first tap's own start raced the system's registration
  on a device; still never from previews, the snapshot suite or the storybook, because
  `RootCallLifecycle` only calls `robotChanged` outside preview mode, and registering with the
  system's call service from a snapshot run is the class of side effect `CameraSession.deinit`'s
  guard exists to prevent. Never `invalidate()` it; `reportNewIncomingConversation` is never
  called — outgoing only, so no ringtone and no PushKit.
- **`Apps/Project.swift` declares two background modes, and only one of them is about the
  background.** `audio` keeps the WebRTC session running when the app leaves the foreground.
  **`voip` is what entitles the app to perform a call transaction at all** — without it
  `ConversationManager.perform` throws `unentitled` and no call is ever created. #111 shipped
  with `audio` alone on the reasoning that `voip` is "for receiving calls via PushKit"; that is
  the wrong reading of the key, and the symptom was the whole feature silently degrading to the
  bare microphone on every tap. It brings no PushKit with it: nothing registers for a VoIP push
  and `reportNewIncomingConversation` is still never called. Declaring `voip` without PushKit is
  a question App Review can ask (guideline 2.5.4) — this app really does carry two-way VoIP
  audio, and the justification belongs in App Review Information beside the `network.server` one.
  `CallProjectLockstepTests` holds both modes.
- **The call history renders `Handle.value` verbatim, and that is the only place a name can go.**
  Not `displayName`, and not a membership update: `Conversation.Update(members:activeRemoteMembers:)`
  was reported on a device and the Recents row went on printing the value. So the handle carries the
  robot's own name and falls back to `deduplicationKey` — a row reading `b68ff6bbe47f0608` names
  nothing to anybody, and one was reported from the field. **That fallback is unreachable today, and
  it is worth knowing why before hunting for it**: `robot_name` is required in the daemon spec, so a
  LAN handshake names even a robot nobody renamed (`reachy_mini`), and `CentralRobot.displayName`
  ends in `peerID` rather than in nil. A hardware-id row therefore comes from a build older than
  this entry, not from a live path. What could bring the fallback back is a spec refresh that makes
  `robot_name` optional, which is why `RobotConnectionHandshakeTests` holds the property rather than
  this paragraph alone. The cost is that a Recents redial arrives
  naming the robot by **name** while a donated intent names it by **identity**, which is why
  `CallRequestRouting.decide` takes both and `CallRequestInboxTests` holds each direction.
  `activeCall.robotID` stays the identity throughout (rule 4); only the handle is human-facing.
- **Every step of the start chain logs** to subsystem `com.alexey1312.ReachyMini`, category
  `RobotCall` — the start being attempted, the system performing an action and the state it left
  behind, every ending and its cause, permission refused, no robot identity, `perform` throwing,
  action timeouts, unexpected actions, manager resets. "The mic button does nothing" is diagnosed
  by reading that category in Console.app with the device attached; it shipped once with every
  one of those paths silent, which is why this bullet exists. **Nothing here may be `.debug`** —
  the log store drops that level by default, so a `.debug` line is a line that is not there when
  the field report arrives. That is what happened to the one message naming the attempted start.
- **The `#if os(iOS)` is a platform fork, not a version gate.** LiveCommunicationKit is
  `@available(macOS, unavailable)` outright — no macOS floor bump brings it back, unlike the
  Control Centre widgets' fork. The public surface is cross-platform so no caller carries an
  `#if`; on macOS `toggleMic`/`startCall` degrade to the direct `setMicEnabled` toggle the app
  always had, bit for bit.
- Fulfilling an `EndConversationAction` **is** the end signal — `reportConversationEvent` after it
  double-ends the conversation, which is why `performedEnd`'s effects carry no report and only
  endings the system did not initiate (`sessionBecameIneligible`) do.
- **The app hangs up through the system, not locally, and it must be able to hang up at all.**
  `CallEndButton` sits beside the microphone whenever `activeCall` is filled, and `endTapped` emits
  `performEndAction` — a real `EndConversationAction` through `ConversationManager`, so the Lock
  Screen's End and this one are one funnel and the ending still arrives back as `performedEnd`.
  It exists because #111 only ever _received_ that action: ending belonged to the system UI alone,
  and **iOS does not draw its call UI over the app that owns the call** — which is exactly where
  somebody watching the robot is sitting. Reported from the field as a call that could not be
  stopped, seven minutes long. A refused end closes the call locally rather than leaving a dead
  button, the same lesson `startFailed` carries.
- A call ends on `.failed`, robot asleep/disconnected, or the viewport target dissolving —
  **never on merely leaving `.streaming`**. `CameraSession` self-heals through `.connecting`
  (a stalled attempt's one retry, a failed peer, a LAN lull) and the mic track comes back with `attachMicTrack`'s
  `track.isEnabled = isMicEnabled`, so a call rides a renegotiation out. `RootCallLifecycle` in
  ReachyUI owns that predicate.
  It asks from the tap on (`keepsSessionAlive`), and a viewport with no camera ends the call too:
  the 3D model takes the camera away, so the call would be silent with no button on the screen.
  Over the relay `ViewportModel.stopCamera()` also mutes the camera that it lets go of.
  `.stalled` ends a call the way `.failed` does:
  the session has spent its two attempts, and a probe up to a minute later is nothing a call can wait for.
  **Known remainder: `.failed` is not only a stream that died.** `CameraSession.accept()` sets it
  on its own renegotiation path when the peer cannot be built or a description is refused, and
  over the relay `CentralSignalingTransport` yields `.failed` for every refusal and every refused token
  (central that is away under a live session no longer counts, #237). `callMustEnd` treats any
  of those as terminal, so a renegotiation the session would have healed from can still end the
  call. Left alone until it is observed; this is where to start if a call dies mid-stream.
- **The viewport gate reads `keepsSessionAlive`, not `hasActiveCall`.** `activeCall` fills only
  once the system hands the start back, so the permission ask and the callservicesd round trip
  before it were an unguarded window — and a suspend there destroys the `CameraSession` the call
  is being placed over. `RobotCallController.session` is a **weak** reference, and
  `ViewportModel.stopCamera()` drops the last strong one, so every later `applyMic` lands on nil
  while the replacement session starts at `isMicEnabled == false`. The first-ever tap lands in
  exactly that window, because the microphone prompt takes the scene out of `.active`.

## Negotiation: a deadline, one retry, then `.stalled` (#155)

**`.streaming` means the peer connection is `connected` — ICE and DTLS both up —
and not that the offer named a video track.**
libwebrtc fires `didAdd rtpReceiver` while it _applies the offer_,
before the robot has seen an answer at all.
`.streaming` used to be declared right there,
so the 10 s watchdog behind it, which asked "not streaming yet?", was always told no and never once fired.
Measured with the answer dropped:
`.streaming` twelve seconds later, the robot's peer still `new`, zero restarts —
a black picture with no spinner, for as long as the app stayed open.
`videoTrack` is still taken at that early moment, so the view is attached before the first frame;
it is the phase that waits.

- **An attempt is one subscription to signaling, and it has 15 s to connect**
  (`defaultNegotiationDeadline`, in `CameraSession+Negotiation.swift`).
  The clock covers every step — the offer that never comes, the answer the robot never gets, ICE stuck in
  `checking` — and stops only for `.waitingForProducer`, which is the robot answering rather than stalling.
  **It starts again at `.sessionRequested`**, which both carriers send when they ask a producer for a session.
  A producer that registers after the wait — a robot just woken, a media server restarted —
  is otherwise a peer status that only the signaling client sees,
  and a robot that then never offered sat in `.waitingForProducer` for ever, with no deadline and no retry.
- **On the LAN this deadline is the only thing that ends a stall.**
  The daemon (1.10+) has a 12 s watchdog of its own,
  but it reports a stuck peer to central only — as `ice_negotiation_timeout` or `peer_connection_failed`;
  for a peer on its own `:8443` socket it logs `stuck mid-negotiation` and does nothing.
  Over the relay those two codes count as a stall exactly like the deadline passing
  (`RemoteSessionEnd.isNegotiationStall`); every other code stays `.failed`, with no retry offered,
  because retrying a robot somebody took is how two devices fight over it.
- **The first stall starts over from the top; the second in a row is `.stalled`.**
  Starting over is a new subscription, not the old one resumed:
  on the LAN a fresh socket and `startSession`, over the relay a fresh event stream and a fresh ask —
  `disconnect()` alone never asked again over the relay, so the ICE-failure restart it used to be was a
  dead end there.
  `.stalled` drops signaling, ends the robot's half and closes both channels,
  and the viewport offers **Try again** (`retry()`), which refills the budget.
  Connecting refills it too, so a stream that drops after working gets the same one retry.
- **Every hang-up says why, because from daemon 1.13.0 the robot listens for it.**
  `unsubscribe(_:)` takes a `SignalingHangUp`:
  `stop()` and `deinit` send `.stop`, a stall and `retry()` send `.redial`,
  and over the relay the reason reaches the robot as `client_stop` or `client_redial`.
  The robot now reads an `endSession` with no reason as central's own bookkeeping,
  and keeps a session whose peer link still carries this device's RTCP or data (pollen-robotics/reachy_mini#1480).
  So the attempt after a stall was refused as `robot_busy_local` for up to 12 s,
  and shown as a robot in use.
  The LAN socket ignores the reason: closing it ends the session there.
- **`CentralSignalingTransport` acts only on an `endSession` for the session it holds.**
  A `superseded` for the ghost a re-dial replaced arrives on the new session's stream,
  and the transport used to end the new session on it.
  It also follows the robot to a new peer id by `install_id` or `hardware_id`,
  because a 1.13 robot registers again after two failed heartbeats,
  and a restart that asked for the old id waited for a producer that never came back.
- **A drop of central's event stream does not end a session that the robot has offered for (#237).**
  From the offer on, video, audio and the data channel go between the two peers,
  and daemon 1.13.0 keeps such a session through a drop of its own central leg (pollen-robotics/reachy_mini#1480).
  So the transport yields nothing when its stream drops under such a session.
  It waits 1, 2, 4 and then 8 s, opens the stream again (`CentralSignalingTransport+Recovery.swift`),
  and the producer list on the new stream asks for no second session, because `negotiate` asks only with none held.
  A 5xx or a 429 from central counts as a drop, and a 429 waits the full 8 s at once.
  A missing or refused token still ends the attempt as `.failed`, because only the person can fix it.
  So does any other 4xx: the same stream gets the same answer, and a retry every 8 s would hide it.
  Before the offer a drop ends the attempt as it always did, because the offer goes to the stream that dropped.
  `CameraSession` has no part in this: the peer connection stays the judge.
  A peer that really dies reports `failed`, the session redials, and that cancels the stream and its wait.
  A reason-less `endSession` for that session is ignored when the producer said `session_liveness: "peer"`,
  as the robot ignores it while its link is live; for an older robot it still ends the session.
  The transport cannot see the data channel, so it trusts the robot's announcement and the peer's own verdict
  rather than the 12 s idle rule the robot applies.
  Each drop and each recovery is a note in `ConnectionJournal`.
- **On the LAN `.stalled` is probed, slowly, until the robot answers.**
  The robot does not say when it is back either,
  and a robot that comes back with its backend still up gives the viewport nothing to rebuild the session on:
  a Wi-Fi outage longer than both attempts, which `RobotSession` sits out on its last status,
  or a media server slower than that to return.
  Before #168 the session reconnected for ever; after it, such a camera stayed "Camera unavailable" until Try again.
  So `scheduleProbe()` waits 15 s, then subscribes once more, on the usual deadline;
  a probe that stalls too doubles the wait, twice, and then holds at a minute.
  The phase stays `.stalled`, Try again included, until the robot answers —
  a robot still away moves nothing on screen —
  and `retry()` during a probe ends that probe's subscription first, because a carrier serves one at a time.
  **Only `start()` and `retry()` call `acquireMedia()`** — not the quick retry after the first stall, and not a probe.
  On a robot whose camera an app released for direct access,
  `POST /api/media/acquire` is a takeover, not a nudge.
  The quick retry used to send it, and so took the camera back about 15 s after an app let go of it;
  a probe would do the same on its own schedule.
  `CameraSessionNegotiationTests` counts the asks through `MediaAcquiring`.
  **So Try again asks first while the media is released** (`CameraStopCaption` in ReachyUI).
  The caption names the app when one is known, and the reader confirms or cancels before `retry()` runs.
  It asks with no app known too: the app poll can be behind, and a program that is not an app can release the media.
  **Known remainder: `start()` asks nobody.**
  A camera that opens while an app holds the released media takes it back at once, before a caption can show.
  When the app holds the camera device itself, the acquire fails, and the caption at `.mediaDidNotStart` names the app.
  When the app uses only the audio, the acquire succeeds, and the app loses the audio with no word.
  The fix needs the robot's status before the first subscription, which `CameraSession` does not have.
- **Over the relay `.stalled` probes three times, and then it gives up** (`CameraSession+Recovery.swift`).
  Each probe is one ask to central, and central rate-limits asks, so the relay cannot probe for ever as the LAN does.
  The waits are the LAN's, 15, 30 and 60 s, and `relayProbeLimit` is 3.
  A probe that finds no robot on central asks nothing and spends nothing.
  The carrier answers `.waitingForProducer`, which stops the clock,
  and the robot's return to central is what asks for a session.
  So the limit counts only the probes that reached a robot and did not connect.
  A probe that the carrier fails, such as a 503 from central that restarts, is one of those:
  it does not end the session, and Try again stays (`signalingFailed`).
  The phase stays `.stalled`, and `recovery` tells the viewport how it stands:
  `.reconnecting` while a probe is still to come, and `.gaveUp` when they are spent.
  At `.gaveUp` the viewport asks for the robot to be switched off and on, which is the advice Pollen's mobile app gives.
  Try again stays in both, and it refills the probes.
  On the LAN `recovery` is nil, and the caption is the one it always was.
- **`robot_stopping` is a lull, not an ending** (`RemoteSessionEnd.isRobotStopping`).
  Daemon 1.13.0 ends every session as it stops, and the daemon comes back after an update or a restart.
  So the session goes to `.stalled` at once and probes, with the full budget.
  It skips the quick retry, because a daemon that is stopping answers nothing.
  A `robot_stopping` that ends a probe spends that probe and refills nothing,
  so a daemon that keeps restarting still reaches `.gaveUp`.
  Every other reason stays `.failed`, and a robot that somebody took is still not tried again.
- **`extendRecovery(for:)` lets the probes of one outage go on past the limit, until a deadline.**
  It is for a robot that is known to be away for minutes, for example during a daemon update over the relay.
  The probes keep their spacing, so the extension costs central at most one ask a minute.
  The first probe that stalls after the deadline gives up as usual,
  and a session that has already given up starts to probe again.
  The extension ends when the stream connects or the session stops.
  Try again keeps it, because the outage is the same.
  On the LAN it does nothing.
  The update over the relay is the caller: `RemoteRobotLink` hands the client
  `RelayUpdateSupport(expectRestart:)`, which calls this, and the session's return after an update asks for ten minutes.
  `RemoteRobotLink` is the one place that holds both the camera and the client, so the wiring is there.
- **Back in the foreground, a relay stream that streamed when the app left is checked** (`RelayLinkUpkeep` in ReachyUI).
  A path that died while the app was in the background reads as connected until ICE consent fails, about 30 s later.
  So `RemoteRobotLink.confirmLink()` sends one `get_version` past the cached identity.
  Silence for the reply budget counts as the peer's own `failed`: one quick retry, with `client_redial`.
  A reply leaves the stream alone, also an error, and so does an ask with no verdict, such as one on a closed channel.
  Only `.background` counts as away, and previews and the LAN do nothing.
- **At termination a relay session hangs up with `client_stop`, within 2 s** (`hangUpBeforeTermination(within:)`).
  Without it, daemon 1.13.0 keeps the session while its peer link looks live.
  It then refuses the next launch as `robot_busy_local` for up to 12 s.
  The termination holds the main thread, and the relay's token comes from `HFAccount`, which is on the main actor.
  So the hang-up is a detached task, and the wait runs the main run loop in short slices instead of blocking it.
  The detached hang-up is the session's `ending`, so the hang-up that `stop()` chains after it starts only when it returned.
  Otherwise the second hang-up could take the session first, and the wait would end while the real one was still on its way.
  Under `swift test` the main run loop does not serve the main actor.
  So the tests hold the hang-up and its bound, and only a device can show that the token arrives in time.
- **Every recovery step over the relay is a note in `ConnectionJournal`.**
  The notes are each probe and its wait, the give-up, the lull, an extension, a silent link and a stream that is back.
  The LAN writes none: its probe goes on for ever, and a note a minute would push every other incident out of the journal's fifty.
  `CameraIncidentFeed` records one `camera-stalled` for each outage, so a probe that stalls too adds no incident.
- **A session that heals keeps its pose and its version fresh.**
  `RemotePoseStream` waits for the pose channel to open again after it ended, and sends `subscribe_pose` again,
  so the 3D model moves again after a recovery on the same camera.
  `RemoteRobotConnection` asks the version again in the first session after the channel ended,
  because a daemon that stopped can come back updated.
- **From daemon 1.15.0 the acquire can say that the robot's media did not start, and then nothing else is tried**
  (`.mediaDidNotStart`).
  The daemon stops a pipeline that cannot start, and stops its central relay with it.
  `POST /api/media/acquire` starts the pipeline again and answers 500 when that start fails too
  (pollen-robotics/reachy_mini#1567), for example while another process holds the camera.
  `RobotConnection.acquireMedia` reads that 500 as `ReachyKitError.mediaDidNotStart`, and it rides `hubClient`,
  because the start waits up to 5 s and the 3.5 s health-poll budget would give up first.
  The attempt then ends before it subscribes: there is no producer to ask,
  and two deadlines would spend 30 s to say less.
  No probe follows, because only an acquire starts that pipeline again, and a probe must not send one.
  Try again does.
  Any other failure of the acquire is what it always was, and the attempt subscribes all the same.
  Over the relay nothing acquires, and such a robot is simply gone from central.
- **Starting over overlaps the old attempt, and three things keep it from leaking into the new one.**
  `CameraSignalingClient` clears only the socket its own loop opened;
  `accept` re-checks `peer === peerConnection` after every await;
  and `peer(_:changedTo:)` ignores a verdict from any peer but the current one —
  a closed peer still reports, and its `failed` would count against its successor.
- **The tests stand the robot up in-process.**
  `ReachyMediaTests` offers from a second peer connection (`LoopbackRobot`) the way `webrtcsink` does,
  and connects to it in milliseconds — so the stall is caused, by not carrying the answer,
  rather than waited out.
  The robot sends video and the `data` channel and **no audio**:
  an audio m-line makes the session attach its microphone track,
  and on macOS, where nothing holds libwebrtc in manual audio mode,
  a sending audio stream starts the capture device —
  which a test process with no usage description is killed for.
  `sim-daemon` was not the reproduction because it could not be:
  on the Mac this was measured on its WebRTC producer never registers
  (the default input is a virtual eight-channel device; see the root `CLAUDE.md`).

## Audio-session ownership

`MediaAudioSession` is the **one** owner of `AVAudioSession` and of `RTCAudioSession` — every
mention of either stays in that file, which is what makes the handover auditable. Three states:

- `.app` — a camera session is up with no call: the app configures
  (`.playAndRecord`/`.videoChat`/`.defaultToSpeaker`) and activates itself, exactly the
  pre-#78 shape.
- `.call` — LiveCommunicationKit owns activation for the call's whole life. The app must not
  touch `setActive` in this state: `cameraSessionStopped()` is deliberately a no-op under
  `.call`, and the ownership flips back only in `callDidDeactivate`, which the system delivers
  through the manager's delegate.
- `.nobody` — release with `.notifyOthersOnDeactivation`, retried 5 × 200 ms because
  `setActive(false)` races WebRTC's audio unit winding down on a background thread; a `try?`
  there made the release silently not happen and other apps' audio stayed ducked. The reclaim
  after a call ends over a still-running camera reuses the same retry shape in the other
  direction.

WebRTC runs in **manual audio mode** from the first touch: `useManualAudio = true` is set in
`MediaAudioSession.init`, which `CameraSession.start()` reaches before any peer connection can
exist, and `isAudioEnabled` is the explicit lever thereafter. The ordering is always
activate-then-enable. If passive robot audio ever regresses on a device, the recorded fallback is
to enable manual audio lazily on the first call instead and accept a first-call glitch — measure
before reaching for it.

**`isAudioEnabled` is a change, not a command — and this is the entry that cost a day.** libwebrtc
raises and drops its audio unit on the _transition_ of that flag, so assigning `true` to a flag
already `true` restarts nothing. The recipe every CallKit+WebRTC guide prints
(`audioSessionDidActivate` then `isAudioEnabled = true` in `didActivate`) assumes the flag is off
whenever no call is up. **It is not off here**, because `cameraSessionStarted()` turns it on for
passive listening — the robot is audible with no call at all. Two correct pieces, incompatible
only together.

What that produced in #111: starting a call made the system interrupt the app's session and stop
the audio unit, `didActivate` arrived ~80 ms later, the handover assigned `true` to `true`, and
the call was **silent in both directions** while passive audio had worked a second earlier. So
`callWillStart()` now sets `isAudioEnabled = false` deliberately, `callDidActivate` turns it back
on, `callDidDeactivate` drops it again and `reclaimForApp` restores it. Every one of those four
lines is load-bearing; deleting any leaves a state where the unit never comes back.

The measurement, because no amount of reading the code shows it — the order is the whole proof:

```
14:12:25.550  Call starting                              (ours)
14:12:26.280  Session interrupted, will stop iounit      (AURemoteIO)
14:12:26.280  Stopping AURemoteIO
14:12:26.356  System activated the call's session        (ours, from didActivate)
```

Read it with `xcrun devicectl device sysdiagnose --destination` and a predicate on
`Starting AURemoteIO`/`Stopping AURemoteIO` beside subsystem `com.alexey1312.ReachyMini`; the
`.notice` lines in `MediaAudioSession` exist to sit next to those and are not decoration.
**A silent call is diagnosed by that timeline and by nothing else** — the daemon's own
"Setting up incoming audio playback" appears whether or not a single sample ever arrives.

**`CameraSession.micVolume` is the only gain anywhere in the call**, and it exists because the
robot has none. The daemon adds no software gain to any playback path and its mixer is already at
100, so a robot cannot play its own sounds louder to match a call — the call has to come down. It
is applied in `attachMicTrack` as well as in the setter, because a renegotiation builds a new
`RTCAudioSource` and the old one's gain goes with it. Measurements, and why the two sources differ
by 10–17 dB in the first place, are in `docs/research/audio.md`.

**The reader can mute the robot's sound on this device, and that mute is a track, not the audio session.**
`setRobotAudioMuted(_:)` sets `isEnabled` on the remote audio track (`CameraSession+RobotAudio.swift`).
libwebrtc then sets the output volume of that receiver to zero,
and back to its old volume when the track is enabled again (`AudioRtpReceiver::OnChanged`).
Nothing goes to the robot: the robot still hears, a call continues, and the microphone track keeps its state.
`MediaAudioSession` does not change, and the call framing does not know about the mute.

- **The flag belongs to the session, and the track belongs to the peer.**
  A renegotiation builds a new peer, and its offer brings a new remote track.
  `accept` reads that track from the receiver of the audio transceiver right after `setRemoteDescription`,
  and applies the flag to it before the first packet arrives.
  That is the same reason `attachMicTrack` applies `micVolume` again.
- **Both builds of WebRTC declare `isEnabled` on `RTCMediaStreamTrack`.**
  This was read in the headers of stasel 156.0.0 and of LiveKit 150.7871.4, the `xros-arm64` slice included.
  So the fallback, a volume of zero on the remote source, is not used.
- `CameraSessionRobotAudioTests` holds the flag through the `RobotAudioOutput` seam,
  and reads the track off a real receive-only audio transceiver.
  A receive-only transceiver sends nothing, so no capture device starts.

Known edge, accepted: if the system never delivers `didDeactivate` after a call (not observed,
but the contract does not promise ordering), the owner stays `.call` and a later
`cameraSessionStopped()` declines to release — the symptom would be ducked audio in other apps
after a call, and this entry is where to start.

## Device checks (nothing headless can cover these)

- Passive path first, before trusting any call work: robot audio audible while just viewing;
  mute/unmute with no call; other apps' audio un-ducks after leaving the camera.
- Unmute → system call UI appears, Dynamic Island while backgrounded, entry in Phone Recents.
- Lock-screen mute and End both land (mute keeps the call; End mutes and ends).
- The call survives backgrounding and leaving the Live tab; putting the robot to sleep ends it.
- A Recents-row tap relaunches into the Live tab and unmutes within the 60 s TTL — and does
  **not** unmute past it, or at a robot other than the one named.
- "Call Reachy" by voice; a relay call's End leaves the robot's control channel alive.
- A refused microphone: no ghost call, the blocked button state appears.
- A healthy robot's camera still comes up at once: "Connecting…" now holds until the peer connects
  rather than until the offer is read, which on the LAN is well under a second. A camera that
  hangs on "Connecting…" for 15 s and then retries is the deadline at work — check the daemon's
  log for `stuck mid-negotiation` before blaming the client.
- On the LAN, with the Live tab open, take the robot off Wi-Fi for longer than 30 s and bring it back:
  "Camera unavailable" turns into a picture again within about a minute, with nobody tapping Try again.
- Over the relay, with the Live tab open, take the robot off its network for about a minute and bring it back:
  the camera shows "Reconnecting…" or "Waiting for camera", and the picture comes back with nobody tapping Try again.
- Over the relay, restart the robot's software (Settings › Advanced › Recovery over Bluetooth › Commands):
  the camera shows "Reconnecting…", not "The robot is shutting down.", and the picture comes back on its own.
- Over the relay, make the negotiation fail while the robot stays on central, for example on a network that drops UDP:
  after three probes, a little over three minutes, the caption asks for the robot to be switched off and on.
  Try again then starts a full set of attempts again.
  With an app running on the robot, the same caption names that app on a line of its own.
- On the LAN, with the Live tab open, start a robot app that releases the media (`POST /api/media/release`):
  the camera stops, and the caption names the app.
  Try again shows "Take the camera back from the app?".
  Cancel leaves the app with the camera.
  Take the camera back brings the picture back, and the app loses the camera and the audio.
  Stop that app without giving the media back: the caption says that a program uses the camera, and Try again still asks.
- Over the relay, put the app in the background for two minutes while the camera streams, then bring it back.
  A dead link dials again within about 10 s, and Settings › Advanced › Diagnostics notes that the robot did not answer.
  A live link shows no change.
- Over the relay, update a Wireless robot from Settings › System update.
  The log fills, the robot restarts, the camera shows "Reconnecting…" for longer than its three probes,
  and the picture comes back within four minutes with the new version in Settings.
- Over the relay, quit the app while the camera streams, and open it again at once:
  the camera connects, and the robot does not refuse it as in use.
  This is the check that the termination's hang-up got its token from the main actor in time.

- Mute the robot's sound with the speaker button: this device goes silent, and the robot still answers a voice.
  Unmute: the sound comes back at once, with no reconnect.
  Mute during a call: the call continues, and the person at the robot still hears you.
  Mute, then make the camera reconnect (the Wi-Fi check above): the sound stays muted after the reconnect.

Untested by design, and the reason in one line each: `RobotCallController`'s adapter needs
callservicesd; `WebRTCDataChannel` and the audio side of `CameraSession` need a live robot on the
other end. What can be held is held: `CallLifecycleTests` (the decision table),
`CameraSessionNegotiationTests` (the negotiation, against a peer connection in the same process),
`CameraSessionCandidateTests` (the one pure static), `CallProjectLockstepTests` (the Info.plist and
metadata declarations the framing leans on), `CameraSessionRobotAudioTests` (the mute of the robot's
sound, through a seam).

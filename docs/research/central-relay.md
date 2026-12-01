# The Hugging Face central relay

How a robot on someone else's network becomes reachable, and what the relay does and does not carry. Written against
the daemon's own client (`.venv-sim/lib/python3.12/site-packages/reachy_mini/media/central_signaling_relay.py`) and
this app's `Sources/ReachyKit/Central/`. Specification, never code to port (rule 1).

Decisions taken on top of this live in [ADR 0003](../adr/0003-remote-access-over-the-hugging-face-relay.md).

## What it is

A Hugging Face Space — `https://pollen-robotics-reachy-mini-central.hf.space`, overridable through
`REACHY_CENTRAL_URL` on the robot and `CentralRelayClient.Configuration.baseURL` here. Both ends authenticate with a
Hugging Face token, and central only ever introduces two peers that presented one for the same account.

It is a **signalling broker, not a tunnel.** Once the WebRTC session is up, video, audio and the data channel flow
peer-to-peer; central sees none of it. The daemon's HTTP port is never exposed, which is why remote access does not
weaken ADR 0001's position.

## Routes

Everything is HTTP with `Authorization: Bearer <hf-token>`.

| Route                   | Shape                                                                                    |
| ----------------------- | ---------------------------------------------------------------------------------------- |
| `GET /events`           | Server-sent events, one JSON message per `data:` line. The inbound half of signalling.   |
| `POST /send`            | One JSON message. The outbound half; some messages answer synchronously in the response. |
| `GET /api/robot-status` | `{robots: [...]}` — the account's robots as central currently sees them.                 |
| `GET /health`           | Unauthenticated liveness.                                                                |

## Message vocabulary

Modelled in `Sources/ReachyKit/Transport/SignalingMessage.swift`, shared with the LAN path — the robot's own
`webrtcsink` signalling server speaks the same dialect on port 8443, which is why one transport seam serves both.

- `welcome(peerID)` — first frame on `/events`; the id central knows this client by.
- `setPeerStatus(roles, name)` — how a peer announces itself. `["listener"]` for this app, `["producer"]` for a robot.
  The `name` is what the robot's owner sees holding their robot.
- `list` → `producerList([Producer])` — robots available to this token.
- `startSession(peerID)` → `sessionStarted(peerID, sessionID)`, or a rejection.
- `sdp(sessionID, type, sdp)` and `ice(sessionID, candidate, …)` — the negotiation itself.
- `endSession(sessionID, reason)` — either side.

## Things that cost time to find out

- **Announce before reporting a connection.** Central evicts peers with no recent inbound traffic, and the robot's own
  relay registers as a producer before flipping its state to connected. A listener that reports itself connected
  before sending `setPeerStatus` is visible to nothing.
- **Presence in the listing _is_ the online signal.** Central sweeps a peer whose lease lapsed, so a robot that is off
  is absent rather than listed as offline.
  So this app remembers each robot central listed with a hardware id, per Hugging Face account and on this device only
  (`RelayRobotStore`).
  A remembered robot that central does not list is a greyed-out row, "Offline · seen …", with a Forget action.
  "Seen" is `last_seen_age_seconds` before the listing that carried the robot last.
  A robot with no hardware id cannot be told apart from the next listing, so it is never remembered (rule 4).
  The empty list is left for an account with nothing online and nothing remembered,
  and it says that a Lite robot never registers with central.
- **Rejections carry short reason codes**, and they mean genuinely different things — `robot_busy` (something is
  running on it, worth retrying), `local_app_started` (somebody walked up to the robot; retrying takes it from them),
  `install_id_takeover` (the same account opened it elsewhere; retrying starts a bouncing match). Modelled in
  `RemoteSessionEnd`, which also carries an unknown code through verbatim so a bug report can name it.
- **1200 requests a minute per token.** Retrying through a `429` turns a limit into a ban, so `rateLimited` is its own
  failure rather than another `http(Int)`.
- **60 s of silence ends the stream.** Central keepalives well inside that; `readTimeout` matches the robot's budget.
- **The end of the stream is not the end of a session.**
  Once the robot has offered, the session's media and data go between the peers,
  and from daemon 1.13.0 the robot keeps it through a drop of central on either side.
  So `CentralSignalingTransport` opens its stream again behind a live session (1, 2, 4, then 8 s apart),
  and only the peer connection decides that the session is over (#237).
  The new stream gets a new peer id, so the transport cannot count on central to bring the old session's messages to it.
  That is why a drop before the offer still ends the attempt: the offer goes to the stream that dropped.
- **`unauthorized` is not worth retrying** — the same token will be refused again. It is the signal to ask for a fresh
  sign-in, which is what `YourReachiesModel.State.needsSignIn` renders.
- **A stalled camera probes central three times, not for ever.**
  On the LAN a stalled camera probes until the robot answers, because the robot's own socket costs nothing to ask.
  Over the relay each probe is an ask to central,
  so `CameraSession` probes three times, 15, 30 and 60 s apart, and then asks for the robot to be switched off and on.
  A probe that finds the robot absent from the listing asks nothing:
  the transport waits, and the robot's return to central is what starts the session.
  `robot_stopping` is waited for in the same way, because the daemon that sends it comes back.
  `extendRecovery(for:)` keeps the probes going for a robot that is known to restart for minutes.
- **A client that ends must hang up.**
  If the app ends without `client_stop`, daemon 1.13.0 sees a peer link that still looks live and keeps the session.
  It then refuses the next launch as `robot_busy_local` for up to 12 s.
  So the app hangs up as it terminates, and it waits at most 2 s for the POST to go out.
- **A link can die while the app is in the background, and still read as connected.**
  ICE consent fails about 30 s after the path goes, and only then does the peer connection report it.
  So when the app comes back to a stream, it asks the robot one `get_version` over the data channel,
  and it dials again with `client_redial` if the robot stays silent for the reply budget.
- **Central lists more than Reachy Minis.**
  Since September 2026 a Micro Duck (`pollen-robotics/microduck`) registers on the same server,
  under the same Hugging Face account, with `kind: "microduck"` in its `meta`.
  A Reachy Mini daemon sends no `kind` at all.
  Central stores `meta` as it arrives and classifies `kind` only for its public counters
  (`docs/META_CONTRACT.md` and `robot_kinds.py` in `pollen-robotics/reachy_mini_central_signalling`):
  `kind`, else the `robot_type` alias, else Reachy Mini,
  compared without case and without any character outside `a-z0-9`.
  `RobotKind` repeats that rule,
  and `CentralRelayClient.robots()` and the daemon's proxied list keep only Reachy Minis,
  because every screen that lists a robot offers to drive it.

## What cannot be tested here

`sim-daemon` cannot stand in for central: it has no token, registers no producer, and `test:sim` therefore never
exercises any of this. Both ends are unit-tested against stubs — `CentralRelayClient` and `CentralSignalingTransport`
over `StubURLProtocol` — but the joint needs a live `RTCDataChannel`, which does not exist outside a real peer
connection. That part is verified by hand, on hardware.
The hang-up at termination is one more such part.
Its token comes from the main actor while the termination holds the main thread,
and under `swift test` the main run loop does not serve the main actor,
so only a quit and an immediate relaunch on a device shows that the hang-up got through.

# Daemon compatibility notes

## Daemon 1.13.0

Released 2026-10-26 (issue #234).
The release notes name telemetry and the eMudhra certificates;
the diff holds 73 commits, and the relay's session rules are the change that matters most here.
Every reply shape below was read off the v1.13.0 source and, where noted, off the daemon itself:
`curl` against `sim-daemon` 1.13.0, and the daemon's own `JsonRpcRelay` driven with a real `AppManager`.

### Telemetry

- `GET /api/telemetry` → `{enabled, disabled_by_env}`; `PUT` takes `{enabled}` and answers the same shape.
  A 1.12 daemon answers 404 (measured), which `RobotConnection` reads as "no setting".
  A failed write is a 500 with `Could not save setting: …`.
- `disabled_by_env` is true while `REACHY_MINI_TELEMETRY` is `0`/`false`/`no`/`off`,
  or `DO_NOT_TRACK` or `HF_HUB_DISABLE_TELEMETRY` is set.
  Nothing is sent then, and a `PUT` still stores the choice (measured).
  `mise run sim-daemon` sets `REACHY_MINI_TELEMETRY=0` unless `REACHY_SIM_TELEMETRY=1`.
- The data channel has `get_telemetry` and `set_telemetry {enabled}`,
  answered `{command, status, enabled, disabled_by_env}`.
  A write that could not be saved answers `status: "error"` with the choice it kept.
  **An older daemon answers an unknown typed command with `{"error": "Invalid command: …"}` and no `command`**
  (`_handle_webrtc_message`), which matches no waiter on `RemoteControlChannel`,
  so `canShareTelemetry` asks the relay only from a version known to be 1.13.0.
- **`X-Reachy-Client`** on any HTTP request or WebSocket handshake names the client to the daemon's counter.
  It must match `^([a-z_]{1,16})/([0-9A-Za-z.+-]{1,32})(?: \(([a-z]{1,16})\))?$`, or it is dropped without a word.
  Types other than `desktop`, `mobile`, `web` and `python_sdk` are counted as `other`,
  and operating systems other than `macos`, `windows`, `linux`, `ios` and `android` as `other`.
  This app sends `hey_reachy/<version> (<os>)` to the daemon's port alone (`ReachyClientHeader`).
  One `client_connected` event per distinct value per daemon run, at most 50.

### Relayed sessions

- **An `endSession` with no `reason` is central's bookkeeping now, not the client hanging up.**
  While the session's peer link is live — the client's RTCP (`on-ssrc-active`) or any data-channel message
  within 12 s (`SESSION_LINK_IDLE_S`) — the robot keeps it (#1480).
  A new `startSession` then ends every session that is settled (10 s old) and idle as `superseded`,
  and is refused as `robot_busy_local` while any one is live.
  So a client that restarts must hang up with a reason: the JS SDK sends `client_stop`, `client_disconnect`
  and `client_redial`, and `SignalingHangUp` sends the first and the last.
- The robot also ends sessions with `robot_stopping` as the daemon stops (bounded at 2 s),
  and negotiation failures (`ice_negotiation_timeout`, `peer_connection_failed`) now reach a relayed client.
  `CameraSession` reads `robot_stopping` as a lull, not an ending, and probes until the daemon is back
  (`RemoteSessionEnd.isRobotStopping`, `Sources/ReachyMedia/AGENTS.md`).
- **The robot registers with central again after two failed heartbeats**, and its peer id changes when it does.
  Its producer `meta` carries `hardware_id` (when the audio board is there),
  `session_liveness: "peer"` and `session_active`.
  `CentralSignalingTransport` follows the robot by `install_id`, else `hardware_id`,
  as the JS SDK's `_redialTargetResolver` does.
- **`session_liveness: "peer"` asks central to keep the robot's sessions while the robot's own stream reconnects**,
  and the robot keeps them as well (`_keep_sessions_on_central_loss`, read at v1.15.1, not measured).
  When its central leg drops, a session with a local peer becomes an orphan.
  An orphan ends when the client hangs up, when ICE consent fails, or when a new `startSession` supersedes it.
  A session that has no local peer yet is dropped at once.
  While it keeps a session, the robot opens its stream to central again at most 10 s apart
  (`KEPT_SESSIONS_MAX_RECONNECT_INTERVAL`), not 60 s.
  Without its per-session idle probe the robot cannot judge a link, and then a reason-less `endSession` ends the session.
  `CentralSignalingTransport` reads the field the same way, and keeps its own session through a drop of its own stream (#237).
- **An `endSession` may arrive for a session the client already left** — the `superseded` for the ghost a re-dial
  replaced — so a client acts only on one naming the session it holds (the JS SDK's #1496).
- The robot bounds each `/send` to central at 5 s; this client bounds its own at 10 s.

### The relay's store (1.13.0)

`jsonrpc_relay.py` at v1.13.0 (#1471, #1477). Errors carry `error.data.reason`, code -32000 unless noted;
missing params are `invalid_params` / -32602, and an unknown verb is `method_not_found` / -32601 —
which is also what 1.12 answers for every verb here.

| Verb | Params | Result | Refusals |
| --- | --- | --- | --- |
| `apps.list_installed` | — | `{apps: [{name, description, url, space_id, title, emoji, private, custom_app_url, custom_app_lan_url}]}`; the last one from 1.16 | — |
| `apps.install_space` | `space_id` (`owner/repo`) | `{job_id, name}` | `not_found`, `busy`, `app_running` |
| `apps.remove` | `name` | `{job_id}` | `busy`, `app_running`; `startup_app` before 1.14 |
| `apps.update` | `name` | `{started, job_id}` | `busy`, `app_running` (did not stop in 25 s) |
| `apps.check_update` | `name` | `{installed, version, update_available, checkable, updating, error}` | — |
| `apps.job_status` | `job_id` | `{job_id, command, status, logs}` | `unknown_job` |
| `apps.restart` | — | `{state, error, info}` | `not_running`, `already_running` |
| `apps.get_startup` (1.14) | — | `{name}`, null for none | — |
| `apps.set_startup` (1.14) | `name`, or null to clear | `{name}` | `invalid_params` for a missing key, `not_installed` |

- **`apps.job_progress` notifications** `{job_id, command, status, line, final}` go to every client,
  one per log line and a last one with `line: null, final: true`.
  They carry no line index, are never sent again, and nothing orders them against the reply that names the job,
  so `RelayAppJobLedger` listens before the first job verb and keeps every job from line 0.
  A line frame can already say `status: "failed"`; only the `final` one ends the job.
- `apps.update` stops the app first when it is the one running.
  `started: false` means a job for that app was already running, and `job_id` is that job.
- **`busy` covers REST jobs too**: the relay refuses while any job in `bg_job_register` is active.
  `apps.start` now refuses with `busy` while that app has a job,
  and `apps.stop` with nothing running answers `not_running` (1.12 sent -32603).
- Before 1.14.0 `apps.remove` refuses the startup app, because clearing it needs the FastAPI state the REST route has.
  From 1.14.0 the daemon owns that watcher, so the verb clears the setting and carries on, as the REST route does.
  `apps.set_startup` needs the key: a bare `{}` is refused, so that nothing clears the setting by accident.
  `RemoteRobotConnection.startupApp()` holds the version gate itself,
  because `PowerOffPlan` and the widgets reach it with no session.
  There is no relay verb for the update summary or the lock.
- `unknown_job` is the LAN's 404 — the job register is in memory — and `RemoteRobotConnection` passes it on as one.

### Smaller changes

- `POST /api/motors/set_mode/{mode}` answers 409 with a `detail` when the robot cannot enter the mode:
  gravity compensation needs Placo, which stock Wireless robots lack (#1454).
  `sim-daemon` accepts it (200, measured), so the 409 is covered by stubs alone.
  The data channel's `set_motor_mode` answers `{error, command: "set_motor_mode"}` for the same case,
  while its success is keyed `motor_mode` — so that error matches no waiter here and sits out the reply budget.
  No screen offers gravity compensation, so that is recorded rather than fixed.
- The catalogue (`list-available`) no longer carries `siblings`, its `runtime` is the Hub's raw shape,
  dates end in `…000Z`, and the HF listing follows the `Link` header past 500 (#1420).
  Nothing this client decodes changed.
- Camera JPEG frames (`MediaManager.get_frame_jpeg`, the Python SDK's) are now browser-safe.
  This client receives H.264 over WebRTC and reads no JPEG.
- **eMudhra (CVE-2026-111943).** The SDK requires `certifi>=2026.10.19`, `pip>=26.2.2` and `uv>=0.13.4`.
  This client trusts Apple's store, not certifi, and is unaffected.
  A robot's own venvs need the in-place update in Pollen's installation guide;
  `/update/start` to 1.13.0 brings the new certifi into the daemon venv by its dependency floor,
  but neither the hash-pinned pip bootstrap nor a uv upgrade.

## Daemon 1.15.0 and 1.15.1

1.15.0 was released on 2026-11-19 (issue #252) and 1.15.1 on 2026-11-24 (issue #253).
Read from the `v1.14.0..v1.15.1` diff.
The spec goes from 82 to 88 operations, and the six new ones are `/api/nfc/*`.
As with 1.13 and 1.14, the changes that matter here are not the headline.

- **NFC (#1554).** `GET /tag`, `GET /status`, `POST /enabled`, `GET /dump`, `POST /erase` and `POST /write`
  under `/api/nfc`, and the same verbs as `nfc.*` on the relay, except `dump`, which stays on the LAN.
  The routes that act on a tag answer 503 while the reader is off.
  This client does not call them: the conversation app owns the hats (`docs/research/accessories.md`).
  The reader is off in simulation, so `sim-daemon` answers only the disabled status.
- **A media pipeline that does not start now stops, and takes the central relay down with it** (#1567).
  Before 1.15.0 it was left dead until the daemon restarted.
  `GET /api/media/status` then answers `available: false` with `released: false`,
  and over the relay the robot is simply gone from central.
  `POST /api/media/acquire` starts it again, also when nothing released it, and answers 500 when it does not start.
  That start waits up to 5 s (`PIPELINE_START_TIMEOUT_S`), so `RobotConnection.acquireMedia` rides `hubClient`,
  and `CameraSession` shows `.mediaDidNotStart` at once instead of spending two deadlines.
- **`POST /api/volume/set` is silent** (#1325). See the audio levels below.
- **A renamed robot advertises its name over Bluetooth** (#1558). See the Bluetooth service below.
- **A failed stop cleanup no longer keeps the app slot** (#1533), and a new daemon kills an app that a dead one
  left running (#1570). See the `stopping` section below.
- **The API answers before the boot Wi-Fi scan ends** (#1572), so a robot that boots is reachable sooner.
  A `/wifi/*` call that holds the lock then wins over the daemon's own hotspot fallback.
- `full` state answers `target_head_pose: null` before any target (#1528), the app web server has the Host and
  Origin guard (#1569), and the job socket flushes what it missed (#1299). Each is above.
- 1.15.1 times pending sign-ins with the monotonic clock (#1577); see the Hugging Face section above.
- 45 unreferenced STLs left the package (#1546). `ReachySimulator` carries none of them.

## Daemon 1.16.0

Released on 2026-12-08 (1.16.0rc1 on 2026-12-04).
Read from the `v1.15.1..v1.16.0` diff; nothing here was measured on a robot.
The spec and `io/protocol.py` are the same files as in 1.15.1,
and #1612 moved the command layer from `backend/abstract.py` to `daemon/commands.py`.
As with the releases before it, the change that matters here is not in a route.

- **The first start of a new daemon on a Wireless updates the conversation app before the API answers** (#1584).
  `update_conversation_app_after_daemon_update` (`daemon/app/startup_app.py`) runs in the FastAPI lifespan,
  ahead of `daemon.start` and the mDNS record, so until it ends the robot refuses connections on :8000.
  - It runs when `last_booted_version` in the daemon's config is not the running version.
    Up to 3 s go to the question whether the Hub has a newer revision; with no internet the next start asks again.
  - An update is `AppManager.update_app`: uninstall, download the Space, `uv pip install`.
    How long that takes on a CM4 is not measured.
  - **A power cut between the uninstall and the install loses the app.**
    The next start finds no conversation app, records the version and does nothing more.
    Only an app that is also the startup app comes back (`ensure_startup_app_installed`).
    So `RobotSession.updateRestartBudget` is ten minutes,
    and the copy asks the reader not to switch the robot off.
  - An app installed from a git branch or a local checkout is left alone.
- **An app update reinstalls that app alone** (`--reinstall-package`, with uv).
  Before 1.16.0 `--force-reinstall` resolved every dependency again,
  and could put a `reachy-mini` newer than the daemon into the shared apps venv.
- **`apps.list_installed` gains `custom_app_lan_url`** (#1615):
  `custom_app_url` with the robot's Wi-Fi address in place of `0.0.0.0` or `::`.
  It is null on a Lite, for an app with no page, and for a page bound to loopback.
  Only the relay sends it; the REST list does not.
- **The cached emotions and dances are refreshed at each start** (#1597), so a new recording reaches every robot.
  Two of them are cues for the NFC hats, and `MoveLibrary.withheld` keeps them out of the lists.
- After a lost face recentres the head, the daemon gives the head back to the client (#1530).
  Before, the client's targets stayed suppressed.
- The Python SDK reconnects by itself (#1574). This client does not use it.

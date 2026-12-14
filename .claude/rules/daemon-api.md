---
paths:
  - "Sources/ReachyKit/**"
---

# Daemon API knowledge

Base: `http://<host>:8000/api`. Port is configurable in our client (upstream hardcodes 8000).

## Spec

- REST: OpenAPI 3.1 at `Sources/ReachyKit/openapi.json`; canonical source
  `https://raw.githubusercontent.com/pollen-robotics/reachy_mini/<ref>/docs/source/API/openapi.json`.
  Refresh with `./bin/mise run update-spec <tag>` —
  the tag of the release `testedVersion` names (`v1.16.0` now).
  Without a tag it takes `main`, which runs ahead of every release.
  The task also normalizes `anyOf: [X, {type: null}]` branches
  that swift-openapi-generator silently drops (`Scripts/normalize-openapi.py`). Swagger UI at `http://<host>:8000/docs`
  when a daemon runs.
- **The committed spec describes a daemon newer than 1.9.0, so a generated call can 404 on a supported robot.** `main`
  is where it comes from, and 1.9.0 is the baseline we accept — the generator cannot know the difference, and neither
  can the version string (a newer daemon still reports `1.9.0` until it is bumped). Five routes are in the spec and
  absent from 1.9.0: `daemon/robot-name` (both verbs), `apps/start-app/{app}/no-evict`, and the three
  `hf-auth/oauth/device/*`. Diff against the robot itself (`curl http://<host>:8000/openapi.json`) before building a
  screen on a route, and gate the feature on a probe rather than on the version — `RobotConnection.handshake` reads
  `robot-name` for the display name and takes its 404 as `supportsRename = false`.
  `RobotConnection.startAppWithoutEvictingRemote` takes a 404 or a 405 for `no-evict` as the plain `start-app`,
  so Talk reads the robot-app lock before it starts.
  The route's own refusal is a 400 (`The robot app slot is already in use`), and it never falls back.
- WebSockets are NOT in the spec (FastAPI omits them). Known endpoints (from
  `reachy_mini/src/reachy_mini/daemon/app/routers/`):
  - `/api/state/ws/full` — full robot state (primary; take everything from here, REST `state/*` is fallback).
    Accepts query parameters that the spec cannot show. Defaults, read off `routers/state.py`:
    `frequency=10.0` (NOT 20 — and since the handler sleeps *after* building each frame, the real rate is a little
    lower), `with_head_pose=true`, `with_body_yaw=true`, `with_antenna_positions=true`, everything else false,
    including `with_head_joints` and `use_pose_matrix`. Modelled in `StateStreamOptions`.
    - **Never send `with_target_*`.** The frame builder asserts on them and the loop's blanket `except` swallows it,
      so the socket stays open and delivers nothing ever again. The only outward sign is a deduplicated
      `Skipping full-state frame:` line in the daemon journal. `StateStreamOptions` cannot express these on purpose.
      1.14.0 puts `target_*` on the `FullState` model (#1458), so the answer stops dropping them
      and each key is null without its flag.
      Up to 1.14.0 the assertion stays: `target_head_pose` is None until something sets a target.
      1.15.0 answers null there instead (#1528).
      The rule stays for the robots before it, and nothing in this client needs a target.
  - `/api/move/ws/set_target` — live teleop
  - `/api/move/ws/updates`, `/api/move/ws/raw/write`
  - `/logs/ws/daemon` — daemon journal (NOTE: mounted at app root, not under `/api`, and ONLY with
    `--wireless-version` — absent on the simulator, upgrade rejected with 403)
  - `/api/apps/ws/apps-manager/{job_id}` — install/remove job stream (prefer over polling `job-status`).
    Before 1.15.0 it could miss a job that ended before the socket opened, and a line from the job's thread
    did not always wake it. 1.15.0 fixes both (#1299); `AppJobMonitor` still polls for the older robots.

## Wireless-only routes

- `/wifi/*` and `/update/*` mount at the app ROOT (no `/api`) and only under `--wireless-version`. The committed spec
  is generated without that flag, so they are absent from it and the generated client cannot reach them — hand-write
  them. A Lite robot 404s; gate on `DaemonStatus.wireless_version`.
- `/update/ws/logs` sends each line as a text frame AND then a `JobInfo` JSON frame repeating those same lines —
  decode JSON first and ignore its `logs`, or every line doubles. The job ends with `systemctl restart`, which kills
  the daemon before a terminal `done`: the socket closing is completion, confirmed by reconnecting and comparing
  versions. `available_version: "unknown"` means the ROBOT could not reach PyPI, not that the check failed.
- **`pre_release=true` is broken below 1.10.0**, on `/update/available` and `/update/start` alike.
  Those daemons rank PyPI's pre-release list as strings, so `1.9.0rc1` outranks `1.10.0rc5`:
  the check answers "up to date" while a newer candidate exists, and the start refuses with 400.
  The fix ships in 1.10.0 itself, so only a stable update gets such a robot past it.
  The client's choice is one app-wide setting, so `RobotSession.availableUpdate` and `startUpdate`
  send `false` to any daemon `refusesPreReleaseUpdates` names, whatever they were handed (#153).
- The daemon's own source is installed at `.venv-sim/lib/python3.12/site-packages/reachy_mini/` — read
  `daemon/app/routers/*.py` and `daemon/app/services/bluetooth/` there rather than guessing a shape. It is a
  specification (project rule 1), never code to port.
- `/wifi/*` routes, from `routers/wifi_config.py`: `GET /wifi/prov_key`, **`POST`** `/wifi/scan_and_list` (a POST
  because it rescans first; uncapped, unlike the 180-byte BLE reply), `POST /wifi/connect_sealed`,
  `GET /wifi/status`, `GET /wifi/error`, `POST /wifi/reset_error`, `POST /wifi/forget?ssid=`, `POST /wifi/forget_all`.
  Plaintext `POST /wifi/connect?ssid=&password=` exists and must never be called — the PSK would go in a query string.
- `connect_sealed` answers `400 decrypt_failed` for a wrong PIN **and** for a `kid` older than the 600 s rotation, and
  409 while another `nmcli` operation runs. It returns immediately and joins on a background thread; on failure it
  removes the connection and re-raises its own hotspot, so the reason ends up in `GET /wifi/error`, not in the reply.
- `GET /wifi/status` is `{mode: hotspot|wlan|disconnected|busy, known_networks, connected_network}` — a joined station
  is `wlan`, not `connected`, and there is **no IP address in it**. The BLE status characteristic is the mirror image:
  live address, no network names. Neither contains the other.
- `POST /wifi/forget` answers 404 for a network the robot never saved and 400 for `Hotspot`. Everywhere else in
  `/wifi/*` and `/update/*` a 404 means the route was never mounted, i.e. a Lite robot.
- **`/cache/*` is the third root-mounted wireless router**, and the easiest to miss: `main.py` guards `cache`, `logs`,
  `update` and `wifi_config` behind the same `args.wireless_version`. Two routes, both `POST`, both from
  `routers/cache.py`: `/cache/clear-hf` deletes `/home/pollen/.cache/huggingface`, `/cache/reset-apps` deletes
  `/venvs/apps_venv/`. Each answers **200 whether it deleted anything or found the directory already gone** — the
  difference lives only in an English `message` the daemon composes, so there is nothing machine-readable to branch
  on and `CacheMaintenanceClient` drops it. A failed `shutil.rmtree` is a 500 with a `detail`.
- **`reset-apps` is `rmtree` and nothing else.** It does not stop the running app, does not ask the daemon to release
  it, and puts no environment back: an app left running has the interpreter it is executing in deleted underneath it.
  Nothing on the robot prevents that, so a client that offers the button owns the guard — `MaintenanceModel`
  refuses while `runningApp` is busy and names the app to stop. It also invalidates **every** answer the session is
  holding about apps, and in two places for two reasons: `RobotSession.resetApps()` drops `appCatalogueCache` and
  `installedAppsCache` — the same pair an install or a remove job drops, because the store would otherwise go on
  offering Open and Remove on rows whose venv is gone — and `MaintenanceModel` re-reads the running app after it,
  which is the one reading the caches do not cover.
  - **It takes each app's instance data with its code, and reinstalling does not bring that back.** `.env`,
    `startup_settings.json` and `user_personalities/` live *inside*
    `/venvs/apps_venv/lib/python3.12/site-packages/<package>/`, so credentials and settings go with the `rmtree`. The
    card's copy has to say so; "every installed app, and the Python environment they share" is true and reads as
    recoverable, which is how it was lost on 2026-08-08.
  - **Nothing reports what a deleted venv used to hold**, so the list is unrecoverable over REST — after the fact only
    `journalctl` on the robot could say what had been installed. `MaintenanceModel.installedSummary` names the apps in
    the confirmation for exactly that reason: it is the last moment those names exist anywhere the user can see.
  - It has no `summary` or `description` in `openapi.json`, and the name says *cache*. Absent documentation is not
    evidence of a harmless endpoint — that inference is what turned a stuck app into lost data.
- `GET /api/daemon/hardware-id` answers one key, `{"hardware_id": "<16 hex>"}` = `sha256(usb serial)[:16]` — the same
  string as mDNS TXT `unit_id` and BLE characteristic `…cdef7`. It is a join key: never reshape it.

## The update over the data channel (1.8.2)

`/update/*` is HTTP, so a relayed robot cannot use it.
From 1.8.2 (pollen-robotics/reachy_mini#1208) the data channel carries the same update.
Read at v1.15.1: `io/protocol.py` (`StartUpdateCmd`, `UpdateProgressMsg`),
`daemon/backend/abstract.py` (the handler) and `daemon/daemon.py` (`_spawn_webrtc_update`).
Not measured: no robot was updated over the relay while this was written.

- **`{"type": "start_update", "pre_release": false}`** is acked with `{"status": "ok", "command": "start_update"}`.
  A refusal is `{"error": <reason>, "command": "start_update"}`, and the reason is the daemon's own sentence:
  `Daemon is stopped`, `start_update is only supported on Reachy Mini Wireless`, `Update already in progress`,
  `No update available`, `Update availability check failed: …`, or `start_update not supported by this backend host`
  for a backend with no media server.
- **The ack comes after a PyPI check on the robot**, with a 5 s timeout on each request,
  so `RemoteRobotConnection` waits 30 s for it instead of the 10 s reply budget.
  The lock is `busy_lock` from `routers/update.py`, so a relayed update and a LAN update never run at the same time.
- **`{"type": "update_progress", "status", "line"?, "error"?}` goes to every client.**
  `status` is `in_progress` for each log line, and `failed` with an `error` when the install raises.
  `done` is best effort and usually never arrives, because the update ends with `systemctl restart`.
  The frames carry no job id, and nothing orders them against the ack,
  so `RelayUpdateLedger` subscribes before `start_update` goes out and makes the job id itself.
- **There is no verb that asks whether there is an update.**
  `RemoteRobotConnection.availableUpdate` compares a fresh `get_version` with `info.version` on
  `https://pypi.org/pypi/reachy-mini/json` (`PyPIReleases`), the field the daemon's own stable check reads.
  The robot keeps the last word: its refusal "No update available" is what the owner reads.
  The relay offers stable releases only, so `pre_release` is always false.
- **`get_version` reads `importlib.metadata.version` each time**, so after pip installs the new package
  it can report the new version before the restart.
  The restart, not the version, is what ends the job here.
- **The restart is the end of the job, and the robot says so in two ways.**
  From 1.13.0 it ends the session with `robot_stopping`, and the camera closes the data channel.
  Before 1.13.0 the peer fails, and the camera replaces it: the channel stays open with no peer for a while.
  The ledger reads both as the restart.
  A frame of the same job after the gap proves that the daemon did not restart.
- **`meta.transport` in central's listing is `wifi` exactly when the daemon runs with `--wireless-version`**
  (`daemon.py`, `transport = "wifi" if self.wireless_version else "usb"`).
  The relayed status keeps `wireless_version: false`, because that field gates `/wifi/*` and maintenance,
  which stay on the LAN.
  `RemoteRobotConnection.isWirelessRobot` reads the listing instead.
- **A Wireless below 1.8.2 has no `start_update`, so over the relay only a reflash brings it up to date.**
  On the LAN its `/update/start` still updates it, with no reset (v1.8.1 `daemon/app/routers/update.py`).
  Pollen's mobile app sends such a robot to the Reachy Mini Flasher, `https://pollen-robotics.com/reachy-mini/flasher/`
  (page title "Reachy Mini Flasher: reinstall ReachyMiniOS", 200 on 2026-11-30).
  `DaemonUpdateScreen` names the same network first and the Flasher second,
  because the reflash resets the robot to its factory settings.

## The Host and Origin guard (1.12.0)

`LocalNetworkGuardMiddleware` (#1423, `daemon/app/middleware.py`) closes two browser vectors
against an API with no authentication: DNS rebinding and a cross-site "simple" POST.
It covers every HTTP route and every WebSocket on :8000. It does not cover :8443,
which is GStreamer's own signalling server.
Measured with `curl` against `sim-daemon` 1.12.0 on 2026-10-16.

- **`Host` must be an IP literal, `localhost`, or a name ending in `.local`** (a trailing dot is allowed).
  Anything else answers **400 `{"detail": "Untrusted Host header"}`**:
  a bare `reachy-mini`, a Tailscale `*.ts.net`, a router's `.home` or `.lan`.
  The port is ignored.
  A link-local address with a zone id passes in either spelling (`[fe80::1%25en0]`, `[fe80::1%en0]`),
  and `URLSession` drops the zone id from the header anyway — it sends `Host: [fe80::1]:8000`.
  `ReachyKitError.untrustedHost` names the 400 at the handshake's first request, `daemonStatus()`,
  which is the only place it can appear first.
- **An `Origin` is checked only on a state-changing request**, which is every method but GET, HEAD and OPTIONS,
  and every WebSocket handshake.
  A request with no `Origin` passes, and that is what this app sends:
  `WebSocketOriginTests` holds it for the sockets, and the HTTP client sets none.
  An `Origin` passes when its host is `.local`, `localhost`, or a loopback, private or link-local IP,
  or when it is `tauri://localhost` or `capacitor://localhost`.
  Anything else answers **403 `{"detail": "Cross-origin request rejected"}`** —
  a public site, `null`, and also a Tailscale address,
  because `100.64.0.0/10` is not a private range to Python's `ipaddress`.
  So a page in `AppSettingsScreen` can write to the daemon only while the robot is reached by a LAN address.
  A refused WebSocket is closed with 1008, which the client sees as a failed handshake (403).
- Duplicate `Host` or `Origin` headers answer 400 `{"detail": "Duplicate Host or Origin header"}`.
- **From 1.15.0 an app's own server on :7860 has the same guard** (#1569),
  and its JSON-RPC `/rpc` refuses a WebSocket whose `Origin` is not trusted with 1008.
  A connection with no `Origin` passes, so `ConversationRPCClient` and the daemon's relay are unaffected.
  `AppSettingsScreen` is not: its page sends its own `Origin` on every write and on its socket.
  So over a Tailscale address the page loads, and nothing on it saves.
  Read from the code at v1.15.1, not measured.
  The guard takes effect when the app's own venv has `reachy-mini` 1.15.0 or newer.

## Hugging Face on the robot (`/api/hf-auth/*`)

The robot's **own** account, which is not this app's — read `daemon/app/routers/hf_auth.py` and
`apps/sources/hf_auth.py` in `.venv-sim`. Linking hands the robot a copy of a token so it can register with central;
this app keeps its own in the Keychain (ADR 0003).

- `POST /save-token`, `DELETE /token`, `GET /status` → `{is_logged_in, username}`.
- `GET /relay-status` → `{state, message, is_connected}`. A Lite robot answers `state: "unavailable"` with
  "Coming soon to Lite version" — a state the relay's own enum does not contain, so decode it tolerantly.
- `POST /refresh-relay`, `GET /central-robot-status`.
- **No route ever returns the token.** `/status` answers a boolean and a username; the OAuth flow below answers a
  status and a username. Delegating sign-in to the robot therefore cannot give this app a token of its own — that was
  checked before building on it.
- OAuth on the robot: `GET /oauth/configured|start|begin|status/{session_id}|callback`, `DELETE /oauth/session/{id}`.
  `start` returns `{auth_url, session_id}` to poll; `begin` 302s straight to Hugging Face for a phone that can only
  open one URL. The default client id is Pollen's own (`71146982-…`, `HF_OAUTH_CLIENT_ID` to override) and its
  redirects point at the **robot** (`http://reachy-mini.local:8000/api/hf-auth/oauth/callback`, or localhost for Lite),
  so it cannot be reused by a client with a custom scheme.
- Daemon 1.9.0 does not mount `hf-auth/oauth/device/*` even though the committed spec has it (see the spec-ahead-of-
  firmware trap above).
  1.10.0 does (#1223):
  `POST /oauth/device/start` → `{status: "pending", session_id, user_code, verification_uri,
  verification_uri_complete, interval, expires_in}`;
  `GET /oauth/device/status/{id}` → `status` of `pending | authorized | expired | error | cancelled`,
  with `username` once authorized and `message` on the two failures, and `expired` for an id it no longer knows;
  `DELETE /oauth/device/session/{id}` → 404 for an unknown one.
  No redirect URI is involved, so it works however the robot is addressed,
  and the robot polls Hugging Face itself and keeps a **refresh-capable** token —
  unlike `save-token`, which stores whatever access token it is handed and nothing to renew it with.
  The first poll that reads `authorized` also starts the central relay on a robot that booted with no token.
- **Daemon 1.12.0 relinks every robot once** (#1367, released 2026-10-15).
  The daemon moves to its own credential store, `reachy_mini_daemon_credentials.json` (mode 0600),
  with "intentionally no migration": a robot linked on 1.11 reads `is_logged_in: false` after the update,
  drops off central, and must be linked again over the LAN.
  It also stops reading `HF_TOKEN` and `hf auth login`.
  The 15 routes and their shapes do not change.
  - **This app never puts a token on a robot that nobody asked it to link.**
    The Apps tab used to do exactly that whenever the robot read as signed out —
    this app's `write-repos` token, over plain HTTP, to whatever host answered `is_logged_in: false`.
    After 1.12 that is every robot once.
    Linking is now always a step in the account sheet:
    a device code from 1.10.0, and this app's token only on a 1.9 robot (`AppStoreModel+HuggingFace.swift`).
  - **A failed sign-in answers one of a few fixed sentences** (#1363), and the detail stays in the daemon's log:
    `Authentication failed. Please try again.`, `Authorization was denied.`, `Login expired. Please try again.`,
    `Sign-in was cancelled. Please try again.` and `Could not save credentials. Please try again.`.
    `Invalid token or network error`, `Invalid or expired session. Please try again.` and
    `Session expired or not found` are unchanged.
    Before 1.12 the same slot could carry `str(e)` from the Hub, which upstream stopped sending
    because it could carry credentials.
    `RobotHFFailureCaption` translates the known sentences and shows a general one for anything else.
    `save-token` answers its sentence as a 400 `detail`, and `saveHFToken` keeps it.
  - **1.15.1 times a pending sign-in with the monotonic clock** (#1577).
    A freshly flashed Wireless boots with its clock at the image's build date,
    and the first NTP sync jumps it forward by days, which expired every pending session at once.
    So on a robot from 1.10.0 to 1.15.0 the first device-code sign-in after a fresh flash can read `expired`
    while the code is still on screen, and the second one works.
    `RobotHFFailureCaption` then says to link the robot again, which is the fix.
  - **`DELETE /token` writes a signed-out record** and advances a lifecycle generation instead of calling `logout()`.
    It also clears every OAuth and device-code session,
    so a client still polling reads `{"status": "expired", "message": "Session expired or not found"}`.
    The answer is unchanged: `{"status": "success"}`, or a 500.
  - `POST /refresh-relay` no longer answers `reason: "relay_unavailable"`; only `relay_not_running` is left.
  - The device-code page the robot relays is opened only when it is `https` on `huggingface.co`
    (`RobotDeviceLogin.approvalURL`).
    Anything on the network can answer as a robot, and the button reads "Open huggingface.co".

## Large data-channel messages (1.12.0)

The WebRTC data channel drops any message over 64 KiB without a word to either side.
From 1.12.0 (#1438) the daemon splits a message over `DATA_CHANNEL_MAX_MESSAGE_BYTES = 60_000` UTF-8 bytes
into ordered frames, `{"type": "message_chunk", "id", "index", "count", "data"}`:
`id` is a 32-character hex string, `index` counts from 0,
and `data` is a slice of 4096 code points of the original text, so the slices joined in order are the message.
A message that fits is sent unchanged.
`DataChannelReassembler` joins them, with upstream's `MAX_CHUNKS = 4096` and the same rule that a gap loses the message.

- **Only the daemon splits, and only on the `data` channel.** The `pose` channel never carries a chunk,
  and the daemon does not reassemble what it receives: a frame from this app over 64 KiB is lost the same way.
  Nothing this app sends comes near that.
- Central relays chunks to a remote session unchanged.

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

## Bluetooth service

Read `services/bluetooth/bluetooth_service.py` in `.venv-sim` — the dispatch table is one `if/elif` chain and settles
most questions in a glance.

- It is **its own systemd unit** (`reachy-mini-bluetooth`, working directory `/bluetooth`), not part of the daemon.
  Every recovery script ends with `systemctl restart reachy-mini-daemon`, so the Bluetooth link survives all of them —
  including `SOFTWARE_RESET`, which erases `/venvs` while the service sits outside it. `PING` therefore proves the
  robot is there, never that a reset finished.
- **An update is the exception: the new daemon restarts the Bluetooth service.**
  At every start the daemon runs `check_and_update_bluetooth_service` (`utils/wireless_version/startup_check.py`).
  It copies its own `bluetooth_service.py` and `commands/` to `/bluetooth` when they are different,
  and restarts `reachy-mini-bluetooth`.
  So the link drops after an update that changed that file, which every update from 1.8.x does.
  The job register goes with the restart, so `UPDATE_INFO` reads `Daemon unreachable` and then `Unknown job`.
  Only the version the HTTP handshake reads afterwards confirms an update
  (`OnboardingUpdateModel`, `docs/research/ble-provisioning.md`).
- The Bluetooth service of 1.8.2 and 1.8.3 is the same file as 1.9.0's, update commands and sealed Wi-Fi join included.
  The service of 1.8.0 and 1.8.1 has neither, so a robot on those cannot be set up over Bluetooth.
- On 1.9.0 the commands are exactly `PING`, `STATUS`, `JOURNAL_{START,READ,STOP}`, `PIN_*`,
  `UPDATE_{CHECK,START,INFO}`, `WIFI_{KEYEX,STATUS,SCAN,CONNECT_ENC,FORGET}`, `CMD_*`.
  Anything else falls through to `ECHO:`, and that echo is how a client tells an older robot apart.
  1.9.0 has **no `SET_NAME`** — renaming is `POST /api/daemon/robot-name`, which 1.9.0 does not mount either, so such
  a robot cannot be renamed at all: its name is whatever `--robot-name` the daemon was started with (default
  `reachy_mini`).
- **1.10.0 adds two** (#1298, #1368), both present in 1.11.0.
  `SET_NAME <name>` needs the PIN session, acks `OK: working` and delivers the real answer on the response
  notification — `OK: Named <name>`, `ERROR: Invalid name` (the route's 422), `ERROR: Set name failed` or
  `ERROR: Daemon unreachable` — by proxying to `POST /api/daemon/robot-name`, which applies the name live
  (status, central and mDNS) without a restart.
  `UPDATE_CHECK PRE` and `UPDATE_START PRE` opt into release candidates; a robot that predates the argument echoes
  the whole command back, which means "retry without `PRE`".
  There is no Bluetooth `PLAY`, `PLAY_SOUND` or `SLEEP` in any released or `main` daemon — #1219 proposed them and
  was closed.
- **1.15.0 advertises the name the user gave the robot** (#1558).
  The service reads `robot_name.json`, the file a rename writes, at start, every 10 s and right after `SET_NAME`.
  A robot that was never renamed keeps `ReachyMini`.
  The name travels in the scan response, because the 128-bit service UUID fills the advert,
  and BlueZ cuts it to 29 bytes.
  The adapter alias follows the name too, because iOS caches the GAP name after a connection.
  So a sighting of the advert alone carries no name, and `CoreBluetoothTransport.merging` keeps the last one.
  While a phone is connected the new advert waits for the disconnect.
- The PIN is the last five characters of the Pollen audio device's USB serial (`38fb:1001`, read from
  `/sys/bus/usb/devices/*/serial`), compared verbatim: not necessarily digits, never case-folded. Do not uppercase the
  input field. Upstream states that serial is printed on the robot — it is **not** a separate code, and no route
  exposes it, which is the point. With no audio board attached the daemon falls back to a fixed `46879`.
- `CMD_*` clears the robot's own auth flag in a `finally`, so the PIN is needed again after every script — whether it
  succeeded or not. Its handler also returns `None` on success, so the reply encoder crashes and the GATT write
  reports an error for a script that ran perfectly.
  **That flag is `self.connected`, and only `CMD_*` reads it** (read in 1.15.1).
  The Wi-Fi, update and name commands check `_is_authed`, the 300 s session below, and a script leaves it running.
  The recovery console asks for the PIN after a script anyway, because the next script needs it.
- `WIFI_STATUS` answers `{"mode", "connected", "known", "error"}` in that order, `known` only inside the session.
  `mode` and `connected` come from `GET /wifi/status`, `error` from `GET /wifi/error`.
  A daemon the Bluetooth service cannot reach gives `mode: null` and an `error` such as `daemon_unreachable`,
  which is no account of the Wi-Fi at all: `BLEProvisioningTransport.reportedStatus` answers nil for it.
- The PIN opens a session of `SESSION_TTL_S = 300` s for everything that answers `ERROR: Not connected. Please
  authenticate first.` without one.
  **Daemon `main` binds that session to the Bluetooth connection that entered the PIN** (GHSA-993g-hgjh-whmf, merged
  2026-09-30): any disconnect clears it, and `CMD_*` must come from the same device.
  So a client that reconnects must ask for the PIN again rather than assume the five minutes are still running.
- `_read_journal` returns `buffer[:480]` and **deletes what it returned**. One BLE read carries ~182 bytes, so the
  remainder of every large chunk is lost for good, and a line is regularly cut in half — `BLEJournalReader` carries the
  tail. The LAN journal is the authoritative one; say so in any UI that shows this.
  - The journal is a byte stream, not a message, so `BLEResponseParser` returns `.payload` **verbatim**. Trimming it
    (as every other reply is trimmed) eats the trailing newline that says the last line is complete, and the reader
    then glues that line onto the next chunk — one corrupted line per read boundary, which looks like nothing at all
    when a chunk holds a single line.
  - `journalctl` exits on its own; the GLib watch removes itself on HUP and every later read answers
    `ERROR: Journal not running`. That is a `JOURNAL_START` away from fixed, not a terminal state.
- `…cdef6` is `", ".join(...)` over the robot's `commands/` directory with `.sh` stripped, `"None"` when empty, in
  `os.listdir` order. Read it; never hardcode the list, and sort it before showing it.

## `stopping` is a one-way door, and no client can open it

Burned on 2026-08-08: `reachy_mini_conversation_app` sat in `state: stopping` indefinitely, both stop and start
answered 400, and the search for another REST way out found `/cache/reset-apps` — which deleted every installed app
and its credentials. The mechanism is entirely daemon-side, in `apps/manager.py`:

- `:283` sets `STOPPING` **before any I/O**, so a wedge anywhere after it is permanent.
- `:275-279` `stop_current_app` raises on `STOPPING` → HTTP 400 `No app is currently running`.
- `:99-106` `is_app_running()` counts `STOPPING` as alive → `start_app` answers `An app is already running`.
- `:357-369` `restart_current_app` calls both and inherits both failures.
- `:355` `current_app = None` is the **last line**, after three unbounded awaits (`process.wait()` after the kill,
  `await monitor_task`, `goto_target`). Only the 20 s subprocess wait at `:301` has a timeout. So a status that still
  names the app means the coroutine is stuck *past* the kill: the app is already dead, the slot is not.
- The robot-app lock is released in the monitor's `finally` (`:255-261`), i.e. **before** the untimed return-to-zero.
  So `robot-app-lock-status` reports `free` while `current-app-status` still names the app. Neither is lying.
- Unchanged in upstream `1.10.0.dev0`. Not fixed above us.

**No parameter exists to do this differently.** `POST /api/apps/stop-current-app` takes nothing at all — no body, no
`force`, no `timeout` (the internal `stop_current_app(timeout=20.0)` is not exposed); `start-app/{name}` takes only
its path component. `check-updates?force=` is the only `force` anywhere in the daemon.

**Nor can a client cause it.** Two hypotheses were checked and both are dead: uvicorn 0.52.1 does **not** cancel the
ASGI task when the client disconnects (`connection_lost` only sets `cycle.disconnected`, in both `h11_impl.py` and
`httptools_impl.py`; the sole `.cancel()` is the keep-alive timer, and there is no `BaseHTTPMiddleware` in the chain),
so our 35 s and 6 s budgets cannot abort a stop in flight. And `play_move` never waits on its guard:
`_try_start_move` takes a re-entrant lock **non-blocking**, on the one event-loop thread every route runs on,
so it never even refuses (`backend/abstract.py`, see the move-task section below).
Nothing we hold — teleop, the state stream, the camera — can stall return-to-zero;
a move of ours would run beside it instead.

**`POST /api/daemon/restart` does not clear it.** It restarts the motor backend, not the FastAPI process that holds
the slot (`daemon/daemon.py:473-536`, whose own docstring says so). The only ways out are `systemctl restart
reachy-mini-daemon` — reachable from this app as BLE `CMD_RESTART_DAEMON`, which the `reachy-mini-bluetooth` unit runs
as root — the tail of `POST /update/start`, or a power cycle.

**Which await hung is answerable, from the robot's journal.** The daemon's own log lines bracket every one, so the
last `apps.manager.runner` line names the place: `App stopped successfully` → stuck on `await monitor_task`;
`App did not stop within timeout, forcing termination` → stuck on the kill/reap; `Returning robot to zero position` →
stuck inside `goto_target`; `Could not return to zero position:` → not stuck at all, the slot would have cleared.

Client-side, `RunningAppModel` puts a deadline on the two transitional states (40 s stopping, 120 s starting) and the
dock then names the wedge and refuses both controls, because the daemon can only answer 400 for either. **Only a poll
that answered advances that deadline** — an unreachable robot leaves the last status in place, and timing it as if it
were fresh reports a Wi-Fi blip as a wedged daemon. And the two are not one situation: a stuck `stopping` means the app
is dead and the slot is not, while a stuck `starting` means nothing ever ran, so `WedgedAppNotice` reads the state
rather than assuming a stop.

Upstream found one cause of that wedge in #1523, open at 1.14.0:
the pose reading after the process exits sits outside any `try`, so a raise skips `current_app = None`.
1.14.0 keeps `get_current_head_pose()` there and adds `stop_running_move()` beside it.
#1533 also names a stop whose client goes away as a cause.
**1.15.0 fixes that cause** (#1533): the return to zero sits in a `try`, and `current_app = None` in its `finally`.
An await that never returns still wedges the slot, so the client's deadlines stay.
1.15.0 also records each app it starts under `running_apps/`,
and the next daemon kills an app whose daemon died (#1570).
This client does not give up first: the LAN route runs on the 35 s session and the relay's `apps.stop` waits 30 s,
against 20 s for the app, 1 s for a left-over move and 1.5 s for the lift.

## An app's own control surface (`/rpc`) — not the daemon's

A robot app may serve its own settings and semantic status on a port of its own. The daemon only reports it, in
`AppInfo.extra["custom_app_url"]`, and it reports it **unresolved**: `local_common_venv._get_custom_app_url_from_file`
regex-scrapes the literal out of the app's `main.py`, so what arrives is the app's *bind* address. Conversation App
1.0 declares `http://0.0.0.0:7860/`.

- **Take the port, discard the host.** `0.0.0.0` dialled from a phone is the phone. The robot's address belongs to
  the session; `RobotApp.customAppPort` exists to make that split hard to get wrong, and the daemon's own relay
  rewrites the host to `127.0.0.1` for the mirror-image reason. The key can be absent or explicitly `null` when the
  scrape found nothing, so every caller carries a default.
- **`current-app-status` does not carry any of it.** `AppManager.start_app` builds the status as
  `AppInfo(name=app_name, source_kind=INSTALLED)` with an empty `extra`, so the running app arrives with no title,
  no emoji, no description and **no `custom_app_url`** — while `list-available/installed` has all four for the same
  entry point name. A client that reads the port off the status alone therefore never offers an app's settings on a
  real robot. `RobotSession.describedFromInstalled` joins the two; do not add a route for it, there isn't one.
- **The same port serves the app's own settings page, at `/`** — the conversation app logs `Serving settings UI from
  …/static` as it comes up. There is **no daemon route for any of it**: an app's configuration (personalities,
  voice, backend) is reachable only by dialling that port, which is why the app shows it in a `WKWebView`
  (`AppSettingsScreen`) rather than natively. `RobotSession.appSettingsURL(for:)` builds it and, unlike
  `ConversationRPCClient`, does **not** fall back to 7860: a background stream nobody sees may guess, a row someone
  taps may not, and an absent key is the daemon's only signal that an app serves no page at all.
- **The page dies with the app process.** It is served by the app, not by the daemon, so a crashed app takes its own
  settings down with it — at its worst exactly when a bad setting is what crashed it. A profile directory under
  `user_personalities/` with no `profile.md` in it does that: `Failed to initialize tools`, exit code 1, and the
  settings that would fix it unreachable until the app starts. Fix that class of thing on the robot.
- **Conversation App 1.0 speaks JSON-RPC 2.0 over WebSocket `/rpc`.** The REST `/api/v1/*` + SSE
  `/api/v1/conversation_events` of v0.10.0 is retired, not extended.
  v1.0.1 requires `reachy-mini>=1.10.0rc5` **in the app's own venv**,
  so `/rpc` answers on a robot whose daemon is still 1.9.0.
- **Consume `conversation.turn` `{state}`, not `conversation.activity` `{reason}`.** The app's own web UI subscribes
  to `activity` and maps the raw reasons itself (`static/js/orb.js`); `turn` carries the mapped
  `listening / thinking / speaking / ready`, deduplicated server-side, and the comment beside it in `console.py` says
  it is there "for clients without that mapping (mobile)". Copying the frontend is the wrong instinct here.
  Also broadcast: `conversation.transcript` `{role, text, final}` and `conversation.level` `{role, rms}` — the
  latter throttled server-side to 15 Hz and scaled into `0…1`, with the app's own comment saying the cap is "so it
  stays light on the DataChannel".
  On v1.0.x the app answers 21 request methods:
  `conversation.{status,mic,say,interrupt}`, `backend.config`,
  `personalities.{list,all,load,avatar,save,delete,apply}`, `voices.{list,current,apply}`,
  `profile_tools.{get,save,reset}` and `tool_spaces.{list,add,remove}`.
  This client makes ten calls to nine of them (`ConversationRPCClient+Requests.swift`),
  and from app 1.2.0 also `conversation.history`, `language.get`/`set`, `memory.list`/`forget`/`clear`/
  `set_enabled` and `vision.get`/`set` (`ConversationSettingsModel`).
  The personality editor calls `personalities.all`, `save` and `delete` (`Conversation/Personas/`).
- **`personalities.save {name, instructions, voice?, greeting?, tools_text?, overwrite?}`** answers
  `{ok, value: "user_personalities/<name>", choices}`.
  `name` is the bare name, `[a-zA-Z0-9_-]+` after a trim (`invalid_name`),
  and the instructions may not be blank (`invalid_instructions`).
  `overwrite` defaults to whether `tools_text` was sent, so an edit sends `overwrite: true` itself;
  without it a name that exists is refused as `profile_exists`.
  Without `tools_text`, the app keeps the existing profile's tools
  or uses the packaged defaults for a new profile.
  A copy sends the source profile's `tools_text`.
  Without `voice`, the app writes its default voice into the profile.
  An empty `voice` does the same up to app 1.2;
  from 1.3.0 it makes a profile with no voice of its own, which follows the default.
  So the editor sends an empty one for the default voice.
  `personalities.delete {name}` takes the identifier as listed, and refuses the personality in use
  or the startup one as `profile_in_use`, and one the app ships as `not_deletable`.
  All of them answer `profile_locked` while the app is locked to one profile.
- **App 1.2.0 (released 2026-11-04) adds a request each for language, memory, vision and the run's history.**
  Read from the `v1.2.0` tag, not measured on a robot.
  `language.get`/`set {language, scope}` (`set` restarts the voice backend),
  `memory.list` → `{facts: [{id, text, createdAt}], max_facts, enabled}`,
  `memory.forget {id | query}`, `memory.clear`, `memory.set_enabled {enabled}`,
  `vision.get`/`set {enabled}` → `{enabled, forced_off}` (registered only when the tool dependencies are there),
  and `conversation.history` → `{events: [{method, params}]}`.
  `conversation.status` also answers `personality`, `voice`, `language`, `memory_enabled`, `vision_enabled`
  and `has_hf_connection`.
  The app needs `reachy-mini>=1.11.0` in its own venv.
- **App 1.3.0 (released 2026-12-02) gives each personality a voice of its own, and that split `voices.apply`.**
  Read from the `v1.3.1` tag, not measured on a robot.
  - `voices.apply {voice}` now lasts until the next change of personality or the next start.
    Up to 1.2 it also kept the voice.
    `voices.save {voice}` keeps it, as the voice of the personality in use.
    `RobotSession.saveConversationVoice` sends `voices.save`, and `voices.apply` to an app that answers `-32601`.
  - **Both answer `ok: true` for a voice that could not be set**, with the reason in `status`
    ("Failed to change voice: …"). So `ConversationVoiceModel` reads `voices.current` back.
  - `conversation.personality {profile}` is pushed for every change of personality:
    from a client, from the app's own page, and from an NFC hat.
    `profile` is the identifier that `personalities.list` answers as `current`.
  - `conversation.status` adds `gestures_enabled`, `gestures_level` and `nfc_*`.
    `gestures.set_enabled {enabled}` answers `{enabled}`, and `gestures.set_level {level}` answers `{level}`:
    `when_necessary`, `when_sure` (the default), `when_unsure` or `every_sentence`.
    The gestures are on by default, so a robot that gets the new app starts to move while it talks.
  - `rfid.*` drives the NFC hats, and `ConversationAccessory` is this client's reading of it.
    `rfid.status` and the pushed `rfid.tag` carry the same object, with the tag in `accessory {state, personality}`.
    The app pushes only a change, so each opening of the feed reads `rfid.status` as well.
    An app before 1.3.0 answers `-32601`, and a robot with no reader answers the state `unavailable`:
    the screen shows nothing for either one.
    - `rfid.link_tag {personality}` takes the identifier that `personalities.list` answers as `current`.
      The reply waits for the daemon's write, 12 s at most, after a read of the tag.
    - `rfid.erase {full}` waits 30 s at most.
      This client always sends `full: false`, as the app's own page does.
    - Both outlast the 10 s that an ordinary verb gets,
      so each has a budget of its own (`linkTimeout`, `eraseTimeout`) on both transports.
    - `rfid.open_add_on_store` opens a browser on the robot's own host, and it has no caller here.
  - `personalities.set_default` is new as well, and has no caller here.
- **`conversation.phase` is live from app 1.2.0, with one phase.**
  The go-to-sleep tool sends `{phase: "ended", reason: "sleep"}` before the sleep move and before the app stops
  (`main.py`, `emit_phase`).
  Up to 1.1 the emitter existed and nothing called it.
  `ConversationEvent.ended` carries it, and a phase other than `ended` is ignored.
- **From app 1.2.0 a transcript frame can be `final: false`.**
  The user's words are sent while they are spoken, debounced, and each frame carries the whole line so far
  (`_emit_debounced_partial`).
  So a caller replaces the trailing non-final line of that role and appends everything else.
  Up to 1.1 both emission sites passed `True`.
- **From app 1.2.0 a final line carries `seq`, and `conversation.history` holds the same numbers.**
  One counter, seeded with wall-clock milliseconds, numbers every recorded event of a run,
  so the numbers rise and are not consecutive.
  The history keeps the last 200 final lines and latency readings in memory and loses them when the app stops.
  A line that is not final has no `seq` and is not recorded.
  The transcript reads the history on every opening of the feed and joins it to the live lines by `seq`.
- `conversation.latency` and `conversation.vad` are pushed too, for the app's own page; this client ignores them.
- **`conversation.say` is not text-to-speech, and it never enters the transcript.** It injects the text as a *user*
  `input_text` item and asks the model to answer it; its own docstring says "Not verbatim TTS (speech-to-speech may
  rephrase)", and only audio transcription emits user transcript entries. So the robot does not read the words out
  and the sent text never comes back. Anything naming this feature has to say "give Reachy something to respond to",
  never "have Reachy say…" — the same honesty test #121 applied to the `phone` App Intents schema. It also barges
  in, clearing whatever is queued for the speaker.
- **The backend takes up to 90 seconds to come up, and `backend_connected` is what says it has.**
  `conversation.status` answers from the moment the app is up,
  and its `can_proceed` only says a Hugging Face connection is configured.
  Until the backend connects, `conversation.say` and `conversation.interrupt` raise `not_running`
  ("no active session") — at startup, and again through the reconnect a personality or backend change starts.
  `loop_unavailable` comes only from the personality and voice operations, while the app's event loop is not up;
  `conversation.status` never raises it.
  The app's own web client retries any failure every 2 s against a 90 s deadline (`static/js/api.js:untilReady`).
  Pollen's mobile app polls `conversation.status` every 1 s for up to 60 s until `backend_connected`,
  shows `backend_error`, and treats `not_running` and `app_unavailable` as transient while the app boots
  (`robot-conversation.ts:waitUntilReady`).
  A client that treats the first failure as fatal is wrong;
  a transport that swallows the reason hides the one state a screen has to narrate,
  so the retry belongs above the transport.
- **The error envelope is `{message, data: {reason}}` with a JSON-RPC `code`**, and the `reason` strings are a
  stable contract — `api.js` calls it "the stable reason" and maps about twenty of them to copy. Match those rather
  than inventing any.
- **There is no initial turn to fetch.** `conversation.status` returns backend/connection config, not a turn, and
  `turn` is push-only and emitted on change. A client attaching mid-conversation legitimately knows nothing about the
  turn until the next transition — `RunningAppCaption` leaves the daemon's "Running" in place, which is the correct
  answer, not a gap to paper over. The lines said so far are another matter from app 1.2.0: `conversation.history`.
- **Daemon 1.10.0 relays all of it over the WebRTC DataChannel, and this client uses both paths.**
  `daemon/jsonrpc_relay.py` routes by namespace: `apps.*` it answers itself, **everything else** — `conversation.*`,
  `personalities.*`, `voices.*` — it relays to the running app's `/rpc`. It holds **one** connection to
  `ws://127.0.0.1:<port>/rpc`, derived from the same `custom_app_url` the LAN path reads, and that connection doubles
  as the subscription: notifications are re-broadcast verbatim to every client. **So a client sends no subscribe
  command of any kind** — unlike `subscribe_logs`, which is what starts the journal. Request ids are rewritten to
  `relay-N` and the caller's own id restored on the reply.
  `ConversationClient`/`ConversationChannel` is the capability, with `ConversationRPCClient` (LAN) and
  `RemoteConversation` (relay) as its two arms; `RobotSession.canControlConversation` carries the version gate,
  because 1.9.0 mounts no relay and each verb would spend a full reply budget finding that out.
- **Up to 1.12 the relay's own `apps.*` is four verbs, and its replies are not the REST shapes.**
  `status`, `start`, `stop` and `install` (`jsonrpc_relay.py:_handle_apps`, unchanged from #1266 to 1.12.0) —
  no list, no restart, no remove, no update, no startup app.
  1.13.0 adds the store's half, and 1.14.0 the startup app; see "The relay's store (1.13.0)" below.
  `status` and `start` answer `{state, error, info: {name, description, url}}`:
  **no `source_kind`**, which `AppInfo` requires, and no `extra`.
  Decoding `info` as an `AppInfo` therefore threw for every running app,
  so until #158 the relayed dock never showed one and a relayed start the robot obeyed reported a failure.
  `RemoteRobotConnection.AppStatusReply.Info` reads the three fields and files the app as `installed`,
  which is what `AppManager.start_app` calls every running app.
- **`apps.install {name}` is `ensure_startup_app_installed`, and that decides what can be offered (#158).**
  It matches `name` against the installed list by `a.name == name`,
  then against `hf_space.list_all_apps()` — `HfApi.list_spaces(filter="reachy_mini_python_app",
  sort="likes", limit=500)` with the robot's own token — and installs the match.
  So the name is the **Space slug**, JS apps are never found,
  and neither are four of the eleven curated `app-list.json` entries (measured 2026-10-01:
  `marionette`, `marionette-js`, `emotions`, `telepresence`) that only the LAN's HTTP install reaches.
  **A slug names whichever Space the daemon meets first**: `next(a for a in catalog if a.name == name)` over the
  likes-ordered list, and 32 slugs were shared by 97 of 471 Spaces (four `reachy_mini_conversation_app`s), so a
  fork cannot be installed this way at all — `HubAppCatalogue` offers each slug once, as the Space the robot would take.
  It is install-if-missing: an app already there is a no-op answered at once.
  Success is `{"installed": true}`; a refusal is `install_failed`, one reason for "not in the catalog" and a failed
  `pip` alike, told apart only by the sentence.
  There is no job, no log and no progress — one reply, minutes away on a first install —
  and the frame runs in its own task (`run_coroutine_threadsafe` per frame in `daemon.py`), so `apps.status` keeps
  answering meanwhile and the install carries on whether the caller waits or not.
  `HubAppCatalogue` lists exactly that query from the phone, so every card is one the robot can find;
  `RemoteRobotConnection` waits 180 s and reads a silence as an install whose outcome is unknown, never as a failure —
  unless the relay itself is dead (#1421), which one `apps.status` on the reply budget tells apart, because a live
  relay answers it while `pip` runs. It asks before the install and again after a silence.
  **Pollen's mobile app does not call it**: as of 0.11 it lists JS apps from the website's `/api/js-apps` and
  iframes them at their Space URL, so nothing upstream exercises this verb but the daemon's own tests.
- **The relay's own failure vocabulary**, which a screen has to branch on: `not_running` with code **-32000** when no
  app is running, `app_unavailable` when its `/rpc` cannot be reached or the connection dropped mid-call, and
  `method_not_found` / -32601 for a verb the app's build does not have. Those are three different screens — the app
  is gone, the app is there and silent, this build cannot do it — and folding them into one sentence is what
  `RemoteControlChannel.Failure.rpc(code:message:reason:)` exists to stop.
  The app raises `not_running` itself too, with the same code, while its backend is not connected (above),
  and the relay passes that reply on unchanged.
  So over the relay only the relay's own message, "no app is running", says that no app runs;
  on the LAN there is no relay to have said it.
  `ConversationFailure` maps the app's one to `backendNotConnected`, which a screen waits out.
  From 1.12.0 the daemon also answers a request with `reason: "relay_unavailable"`
  ("daemon relay is not available") when its relay loop is already closed — a daemon shutting down.
  It is not a reason to wait, so `ConversationReason` carries it as `.unknown` and the screen shows the daemon's words.
- **Removing an app does not stop it first.** `POST /apps/remove/{app_name}` clears the startup app if it matches and
  then queues `AppManager.remove_app`, which calls `uninstall_package` immediately — no `is_app_running()` check. The
  contrast is one method down: `update_app` *does* check and raises. So a running conversation app can be uninstalled
  out from under itself, and for a window the process keeps serving `/rpc` while the package is gone. A screen must
  therefore treat **the socket** as the authority on whether a conversation is live, never the installed list.

## MVP endpoint subset (what upstream actually calls)

`daemon/status|start|stop`, `daemon/hardware-id`, `daemon/robot-name`, `state/full`, `move/set_target`,
`move/play/wake_up`, `move/play/goto_sleep`, `move/play/recorded-move-dataset/{dataset}/{move}`,
`move/recorded-move-datasets/list/{dataset}`, `motors/set_mode/{mode}`, `apps/job-status/{id}`, `kinematics/info`.

## Timeouts (from upstream `src/config/daemon.ts` — battle-tested values)

- Healthcheck request timeout: 2 s (3.5 s over Wi-Fi); status poll every 3 s (5 s Wi-Fi).
- Connected-state hysteresis: require 2 consecutive successful probes to go "connected"; downgrade immediately on
  failure.
- Job polling: 500 ms; app install timeout 60 s, remove 90 s, start 120 s; stale-job 90 s.

## Facts

- **`POST /api/media/release` gives the camera and the audio to an app, and it stops the relay first.**
  The daemon stops the central signaling relay, then the media pipeline,
  and then sets `media_released` (`daemon/daemon.py:158`, read on 1.15.1).
  So over the relay a release ends this app's session, and on the LAN the camera stalls.
  `POST /api/media/acquire` takes the media back from any app, and the app gets no word of it.
  An app that stops or crashes without an acquire leaves `media_released` true.
  The stopped camera reads that field: its caption names the app when the session knows one,
  and Try again asks first (`CameraStopCaption`).
- **`media/wobbling` and `media/tracking` are write-only, and no route reports whether either is on.**
  `GET /api/media/status` answers `{available, released, no_media}` — that is the media *server*, not these two.
  From 1.15.0 `available` is also false for a pipeline that stopped by itself (#1567).
  `GET /api/media/tracking/face` answers `{detected, x, y, roll, ts}`, where `detected: false` means "tracking off"
  and "tracking on, nobody there" alike. State is held in `backend._tracking_enabled` / the media server and reaches
  no response. So a toggle here has no source of truth but the client's own memory, and any app on the robot can
  change it underneath: `enable_wobbling` is an SDK method (`reachy_mini.py:235`) apps call for themselves.
  - **`wobbling` is audio-reactive, not idle motion.** The route's own words: audio played on the daemon — sounds,
    incoming WebRTC audio — is analysed into head movement. A silent robot with it enabled does not move. Since this
    app sends the phone's microphone to the robot (`CameraSession`'s `reachy-mic` track), what it buys is a head that
    moves while you talk *through* the robot. There is no daemon route that makes a robot fidget while idle.
  - **`wobbling/enable` answers `{"status": "ok"}` even when it did nothing**: the call is inside
    `if backend._media_server is not None`, and the return is outside it. A 200 is not evidence it took.
  - `tracking/enable` is the honest one — `{"status": "ok"|"unavailable", "enabled": bool}`, `false` exactly when
    there is no camera (`enable_head_tracking` returns False only on `_media_server is None`). It takes
    `{weight: 0…1}`, where 0 pauses the worker without stopping it.
  - **Tracking is faces and only faces, and it aims the head.** `enable_head_tracking` builds a `FaceTracker`
    (`vision/face_tracking.py`), whose first line names its detector: **YuNet**. There is no hand, body or pose
    detector anywhere in the package, and the output is one `FaceTarget {detected, x, y, roll, ts}` composed into the
    head aim as `linear_pose_interpolation(pose, aim, weight)`. So "follow my hand" is not a weaker version of this
    feature, it is absent — and it cannot be added client-side, because the tracking runs in the daemon and the
    client only switches it on.
- **The sound files are a real library and a temporary one, and both halves matter.** Four routes, all measured
  against a Wireless unit on **daemon 1.9.0, 2026-08-17** — so unlike the five routes above, these are *not*
  spec-ahead-of-firmware and a supported robot serves them.
  - `GET /api/media/sounds` → **`{"files": [...]}`**, one key, sorted by `os.scandir` order through `sorted()`. It
    lists `/tmp/reachy_mini_sounds` **and nothing else**: the daemon's built-in assets are playable by name and
    cannot be enumerated by any route, so a soundboard's content is whatever has been uploaded.
  - **`/tmp` is the whole storage.** A reboot (or a tmpfs sweep) empties it, and no route ever returns a sound's
    bytes — `GET` answers names. So the durable copy has to live on the client, and a sound the robot has but the
    client does not is unrecoverable. `SoundLibraryStore` is this app's half of that, in the App Group's
    *Application Support* rather than `Caches` for exactly this reason.
  - **Before 1.14.0 `POST /api/media/play_sound` answers `{"status": "ok"}` for a name that matches nothing.**
    `media_server.py` logs "Sound file … not found in assets directory or given path" and returns. Same shape as
    `wobbling/enable`: a 200 is not evidence of a sound. Only a listing beforehand can establish it, which is what
    `RobotSoundPlayer` and `SoundboardModel` both do before playing.
    From 1.14.0 that is a 404 with `no such sound: not uploaded, not a file, not an asset` (#1537),
    measured against the simulator, and the data channel answers the same words as an `error`.
    The listing stays, for the older robots.
  - **`POST /api/media/sounds/upload` is `multipart/form-data`, field name `file`.** Validation is two-stage and the
    order is visible in the two different 400s: the extension allow-list first
    (`.wav .mp3 .ogg .oga .opus .flac .m4a .aac`, answered as `Unsupported file extension; allowed: …`), then a
    GStreamer content probe (`Unsupported or invalid audio file`) on a temp copy that is `os.replace`d into place, so
    a partial or invalid file never appears under the public name. Success is
    `{"status": "ok", "path": "/tmp/reachy_mini_sounds/<name>"}`. **`MAX_SOUND_UPLOAD_BYTES = 25 MiB` is declared,
    documented in the route's own docstring, and never compared against anything** — the body is streamed to disk in
    1 MiB chunks with no size check — so a client-side cap is the only cap there is.
  - **`DELETE /api/media/sounds/{filename}` is the one route on this surface that reports existence**: 404
    `File '…' not found` for a name it does not have, 400 for any name that is not already its own basename. `GET`
    cannot make that distinction — `{"files": []}` is the answer for an empty directory and for no directory alike.
  - **Only playing needs a backend.** `play_sound` and `stop_sound` take the `get_backend` check and answer 503
    without one; `sounds`, `upload` and `delete` depend on nothing and work on a robot whose motors were never
    enabled. So a soundboard can be filled and tidied while the robot is off, and only its play button is gated.
  - `clear_incoming_audio` is a barge-in primitive for a conversation app — it drops WebRTC audio already queued for
    the speaker — and is not part of the sound library.
- **`control_loop_stats` is the only live health telemetry the daemon publishes, and two fields beside it are dead.**
  `backend/robot/backend.py` refreshes the dictionary once a second with `mean_control_loop_frequency` (~100 Hz on
  healthy hardware), `max_control_loop_interval`, `nb_error` (cumulative since the backend started) and
  `motor_controller`. It fills them only after averaging more than one interval, so the first second of a backend
  carries a controller name and nothing else, and **only the real robot backend fills it at all** —
  `MujocoBackendStatus` and `MockupSimBackendStatus` carry a motor mode and an error and no loop, and
  `RemoteRobotConnection` synthesises a relayed status from the motor mode alone. An empty dictionary is therefore
  the normal answer for three ordinary situations, not a fault. Read through `DaemonStatus.controlLoop`.
  - **`last_alive` and `ready` are in the schema and daemon 1.9.0 never writes either.** `RobotBackendStatus` is
    built once at backend start-up with `last_alive=None, ready=False`; the control loop then updates
    `self.last_alive` — the backend's own attribute, not the status object's field — and `get_status()` refreshes
    only `error` and `motor_control_mode` before handing the same instance back. So the wire carries
    `"last_alive": null, "ready": false` for the entire life of a perfectly healthy robot, and a "last seen 3 s ago"
    row built on it reads as a robot that has never answered. Readiness is `state == .running`, which is what
    `DaemonStatus.isBackendRunning` uses.
    **1.10.0 makes both live** (#1280, "publish live robot backend status"): `get_status()` now copies `ready` and
    `last_alive` onto the status it returns (`backend/robot/backend.py:346` in 1.11.0).
    Readiness stays `state == .running` all the same, because the minimum is still 1.9.0.
  - **There is no CPU, memory, temperature or disk anywhere in the API.** `psutil` is a daemon dependency and is
    used only to manage processes (`apps/manager.py`) and to list network interfaces (`daemon/utils.py`); no route
    reports any of it. Those come from `/proc` and `/sys` over SSH — `ReachySSH/SystemMetricsReader` — which is
    LAN-only by construction. Do not go looking for an endpoint.
- Daemon process ≠ robot backend. `/api/daemon/status` answers 200 with `backend_status: null` while the backend is
  torn down (`daemon.stop()` sets `self.backend = None`); every route behind the `get_backend` dependency
  (`move/*`, `state/*` incl. `ws/full`, `motors/*`, `kinematics/*`, `volume/*`) answers **503 "Backend not running"**.
  `camera/*` uses `get_daemon` instead, and `/logs/ws/daemon` is mounted at the app root — both outside that gate.
- **Every motion route files a task in one module-level `move_tasks` dict**, so `goto`, `wake_up`, `goto_sleep` and a
  recorded move are indistinguishable in `GET /api/move/running` — which returns `[{uuid}]` and no other field. There
  is no route that names a running move. `POST /api/move/stop` awaits the cancellation before answering, so a 200
  means the slot is already free.
  - **Before 1.14.0 the daemon never refuses a second move, and its own comment says it does.**
    `play_move` opens with `if not self._try_start_move(): return`,
    and `_try_start_move` is `threading.RLock().acquire(blocking=False)`.
    Every HTTP, WebSocket and data-channel route runs `play_move` as a coroutine on the one event-loop thread,
    so the lock is re-entrant there and the acquire always succeeds — on every version from 1.9 to 1.13.
    A second play therefore runs beside the first: both write the head target in turn at 100 Hz,
    and the second `play_sound` restarts the music.
    `_async_play_recorded_move` carries the comment "a double-tap is a no-op"; it is not.
    The client stops every running move before a play — `RobotSession.clearTheFloor`, `RobotMovePlayer`.
  - **From 1.14.0 it refuses, and over HTTP the refusal is easy to miss (#1513).**
    `_IN_MOVE` tells a nested call from a sibling task, and a second move raises `MoveBusyError`.
    `wake_up`, `goto_sleep` and the resets hold the guard for their whole sequence.
    Measured against the simulator on 2026-11-06:
    - `POST /api/move/goto`, `play/goto_sleep` and `play/recorded-move-dataset/…` still answer **200 with a uuid**.
      The refusal reaches only `/api/move/ws/updates`, as `move_started` then `move_failed`
      with `details: "a move is already running"`, and this client holds no such socket.
    - The list tells them apart. An accepted task is in `GET /api/move/running` when the POST answers,
      9 ms on loopback, and a refused one is already gone.
      That is `RobotConnection.requireStarted`, used by `playMove` and `gotoSleep`.
      `wake_up` is left out, because it stands down on a robot already awake at zero.
      Reading the motors would not do: the MuJoCo backend reports `enabled` even after a full sleep.
    - **A refused sleep has to throw before `set_mode/disabled`**, or the head drops under whatever holds the slot.
    - The data channel says so itself: `{"command", "status": "error", "error"}` from `play_recorded_move`,
      and `{"error", "command"}` from `goto_target`, `wake_up` and `goto_sleep`.
      `RemoteRobotConnection.performMotion` turns those words into `ReachyKitError.moveBusy`.
    - **A move from the SDK is on no list.** `running` stays empty under a Python `goto_target` that holds the slot,
      so `clearTheFloor` cannot clear it, and a play over one is refused.
      The reverse also holds: a dance from this app makes a running app's own `goto_target` raise `MoveBusyError`.
      An app that does not catch it dies with a traceback.
      The Moves tab still offers rows while an app runs, as Pollen's dashboard does.
  - **Both recorded-move routes load the dataset before they answer**,
    through `RecordedMoves(dataset)`, which downloads what is not cached.
    Only `DEFAULT_DATASETS` — the two Pollen libraries — are preloaded at startup,
    and a cold load of `Anne-Charlotte/music` took about 15 s.
    A client that gives up first has not stopped the move: the daemon plays it once the load ends.
    The data channel's `play_recorded_move` acks at the same point, after the load.
  - **A stop for a uuid the daemon no longer holds is a 500, not a 404**, and the uuid goes the instant the move's
    coroutine ends — `wrap_coro`'s `finally` pops it, while `stop_move_task` opens with a bare
    `raise KeyError(...)` that no exception handler catches. Measured against the Wireless unit on 2026-08-14: the
    reply is `text/plain; charset=utf-8`, **content-length 21** (`Internal Server Error`), which is Starlette's
    `ServerErrorMiddleware` and the fingerprint to recognise it by — a `HTTPException` would have answered JSON.
    So a dance that merely finished answers a stop exactly as a robot that refused one does, and the only way to
    tell them apart is to ask `GET /running` afterwards. `RobotSession.stopMove` does, because reading the 500 as a
    refusal also skips the parking and leaves the head wherever the last frame put it.
  - **The sound is not part of the move task, and nothing on the robot ever stops it.** `play_move` calls
    `play_sound` (fire-and-forget, GStreamer) and then loops for `move.duration` alone, so a track longer than its
    dance plays on after the uuid is gone — a client that is asleep is a robot that keeps playing music. Only
    `POST /api/media/stop_sound` ends it; `RobotSession` sends it when the poll sees the move end, and
    `refreshMoveActivity()` is what covers the case where the poll was asleep with the app.
  - `/api/move/ws/updates` pushes `move_started` / `move_completed` / `move_failed` / `move_cancelled` with the uuid,
    but **only to listeners already attached** — nothing is sent on connect. Same shape as `conversation.turn`: a
    client joining mid-move learns nothing until the next transition, so a `GET /running` is needed regardless and
    the socket buys only latency. `RobotSession` polls and does not open it.
  - `POST /api/move/goto` is the "return to neutral" the daemon performs for itself after an app releases the robot,
    and **it is not all zeros** — the antennas are not, see the app-release entry below.
    **The generated Swift is not the shape the spec suggests**: `head_pose`'s `anyOf` becomes
    `HeadPosePayload` with one optional per branch (`value1` = `XYZRPYPose`), not an enum, and `antennas`
    (a `prefixItems` tuple) has no generated type at all — it arrives as `OpenAPIRuntime.OpenAPIArrayContainer`.
    An omitted field means "leave that axis alone", so all three are sent explicitly.
- **`target_head_pose` is measured from the base, not from the body, and `target_body_yaw` does not carry the head
  with it.** `AnalyticalKinematics.ik` hands the Stewart platform `head_yaw − body_yaw` (`inverse_kinematics_safe`,
  whose own comment speaks of "the relative yaw between the body and the head"; the Placo engine spells it
  `T_world_frame` and files body yaw as a separate *joint* task). Measured against the shipped
  `reachy_mini_rust_kinematics`, not read off the docs: `(head 30°, body 30°)` returns the six joints of neutral
  bit-for-bit, and `(head 0°, body 30°)` those of `(head −30°, body 0°)`. Nothing in `openapi.json` says so — the
  schema is a bare `number` with no description — and the same convention governs `FullState.head_pose` on the way
  back, which is why `PassiveJointSolver` subtracts body yaw before solving. A client that turns the body without
  adding the same angle into the head pose gets a head that holds its absolute direction and unwinds from the torso.
  - **Two limits follow, and the first one bites silently.** `inverse_kinematics_safe` clamps `body_yaw` so that
    `|head_yaw − body_yaw| ≤ 65°` (`max_relative_yaw`) — so commanding `body_yaw = 180°` with the head left at world
    zero turns the body **65°** and reports nothing. It works the other way too: a large head yaw makes the daemon
    raise body yaw on its own. The second is `max_body_yaw = 160°`, matching the URDF's `yaw_body` limit of
    ±2.79253 rad; past it the body simply stops. Angles must arrive pre-wrapped to `[-π, π]` — `body_yaw = 200°`
    comes out as −95°.
  - **The 65° clamp has no wrap, so a head turned to the back swings the body about 270° at full speed**
    (pollen-robotics/reachy_mini#1640, open on 2026-12-14; daemons up to 1.16.0 have it, and one robot fell over).
    The daemon reads the head's yaw from the first row of the matrix, `atan2(-m01, m00)`,
    so a pitch and a roll together move that reading past ±180° while the yaw we send is still inside it.
    `TeleopTarget.wireYaw` stops the head before that angle, in both channels and after the limiter.
    Its 18° margin is for the speech sway (`wobbling/enable`), which the daemon adds to the target itself.
    Keep the limit after upstream fixes the clamp: robots with an older daemon stay in use.
  - `automatic_body_yaw` is what enables all of that, it defaults to **true**, and `set_automatic_body_yaw` exists
    only on the ZMQ/WS command protocol — there is no HTTP route for it, so anything going through REST or
    `ws/set_target` gets the default. Every backend (robot, mujoco, mockup) shares it, so `sim-daemon` reproduces
    both the frame and the clamps.
- **`apps/start-app/{name}` checks nothing at all, and is outside the `get_backend` gate.** It depends on
  `get_app_manager`, so it answers **200 with a torn-down backend** — the subprocess then dies a few seconds later
  when `WSClient.wait_for_connection` never sees a joint frame, and the daemon files `AppState.ERROR` long after the
  POST returned. At a *sleeping* robot it is worse, because nothing fails: the app runs, reports `running`, and every
  motion it sends is swallowed by disabled motors. `wake_up()` is called from exactly four places in the package and
  none of them is an app start. The daemon does know the sequence — `startup_app.wake_or_start_startup_app_if_idle`
  enables the motors, awaits the animation and only then starts — but it is reachable only by touching an antenna,
  never over REST. The client owns it: `RobotSession.claimRobotForApp` and `RobotAppLauncher.startFreeRobot`.
- **The daemon's return-to-zero after an app is not observed on hardware, and before 1.10.0 the crash path has none.**
  `AppManager.stop_current_app` ends with `goto_target(INIT_HEAD_POSE, antennas=[-0.1745, 0.1745], duration=1.0)`
  unless the head is within `SLEEP_POSE_MAGIC_DISTANCE` (10 magic-mm) of the sleep pose — present in 1.9.0 and in
  `1.10.0.dev0` alike, and reported as not happening on a real unit. `monitor_process` releases the robot-app lock in
  its `finally` and does nothing else, so an app that **exits or crashes** leaves the head wherever its last frame
  put it on 1.9. So the client parks it there, and `[-0.1745, 0.1745]` is the pose to send: ~±10°, "to reduce
  shaking at vertical", and `RobotConnection.zeroAntennas` is the one copy of it. A `goto` issued after
  `stop-current-app` has answered is safe — that route is synchronous, so its 200 lands past the daemon's own
  attempt — and upstream `de6902d8b` adds a debounced `goto_sleep` 1.5 s after the app lock frees, which a robot on
  a newer daemon would run *alongside* the client's parking.
  **Re-checked against 1.11.0, and it is there** (#1294, #1311): when the app slot frees, `request_idle_reset()` waits
  `IDLE_RESET_DEBOUNCE_S = 1.5` s (`IDLE_RESET_HANDOFF_GRACE_S = 15.0` when a successor is expected), then runs
  `reset_to_sleep()`, which ends with the motors **disabled** (`backend/abstract.py:3073` onwards).
  It leaves alone a robot that is already limp *and* at the sleep pose, and a new owner cancels it inside the window.
  `main` is unchanged as of 2026-10-01;
  reachy_mini#1400 asks for the policy to become opt-in, so it may still move.
  **What cancels the reset decides who parks the robot (#154).**
  Three things do, a pending reset and one already moving alike:
  an app starting (`AppManager.start_app`), a remote session taking the slot,
  and any data-channel frame at all (`_handle_webrtc_message` cancels before it dispatches).
  No motion or motor route does — not `goto`, not `play/*`, not `motors/set_mode` —
  so over the LAN a `goto` or a sleep sent after an app runs *beside* the reset: two trajectories on one head.
  `RobotSession.daemonParksAfterApps` is therefore true for a LAN daemon known to be ≥ 1.10.0 that has a media server,
  and there `parkAfterApp()` sends nothing.
  It holds `powerTransition = .goingToSleep` and reads the status every `appStopPollInterval`,
  letting go on the first reading that says asleep, on an app holding the robot again,
  or at `idleResetTimeout` — 12 s against the reset's 7.2 s worst case — and it chases a reset that did not come
  only for a robot it woke for the app, since otherwise whoever cancelled the reset owns the robot.
  The media server is a condition because the reset runs on the loop `setup_media_server` builds:
  `request_idle_reset()` returns at once without one, so a `--no-media` daemon (`no_media` in the status) parks nothing.
  `Daemon.start` also skips that setup for a media server that failed to start
  and for a backend that starts while the media is released (`daemon/daemon.py:435`).
  No status field names the loop, so the gate also needs `camera_specs_name`,
  which only a built media server fills in, and `media_released` to be false.
  That is the state now, not at the backend's start: an app that released the media and died without
  acquiring it again leaves `media_released` true over a loop that exists,
  and the session then parks the robot beside the daemon's reset.
  Over the relay the session keeps its own parking.
  Each of its commands cancels the reset before running, so there they replace it rather than race it —
  and a relayed status read is a `get_state` frame, so watching the reset would cancel it too.
  **From 1.14.0 a stop somebody asked for is not a sleep (#1488).**
  `stop_current_app` runs `reset_to_init()` itself, releases the slot with `cleaned_up=True`, which skips the reset,
  and the robot stays awake at zero with its motors on.
  An app that exits or crashes still takes the reset, on the same 1.5 s debounce.
  Measured against the simulator on 2026-11-06 by head height, with `motor_control_mode` no use there:
  after a stop the head stood at zero for all of a 12 s watch,
  and after `done` and `error` it was on its way to −42 mm about 2.6 s later.
  **The reading tells them apart.** A stop clears the slot, so `current-app-status` answers null,
  and an app that ended by itself stays named as `done` or `error`, which holds for a stop from another device too.
  `RobotSession.parkAfterApp(ending:)` reads that, through `daemonParksAfterApps` and `daemonParksAfterRequestedStop`,
  and a session that kept waiting would hold "going to sleep" for all of `idleResetTimeout` over a robot that stays up.
  The exception is short: when the stopped process exits before `stop_current_app` cancels its monitor,
  the slot reads `done` or `error` until the lift ends, seen once in ten stops on the simulator.
  `watchIdleReset` therefore ends on a slot that clears.
  An `error` app also keeps its slot until somebody stops it: `start-app` answers 400 `An app is already running`.
  **A deliberate sleep with an app running is left to the reset as well (#166), up to 1.13.**
  `RobotSession.sleep()` and `RobotSleep` stop the app first, which frees the slot and schedules the reset,
  so where it applies they watch the motors read disabled instead of playing a `goto_sleep` into it.
  Unlike the parking after an app, a reset that never comes is chased with the sleep that was asked for,
  after `idleResetTimeout` — 12 s, or 9 s for an intent, whose whole command has 15.
  An intent's wait also ends at that command's deadline less the chase itself,
  because the connect and the release spend part of the 15 first.
  The session lets the wait go when an app holds the robot again, since starting one cancels the reset;
  an intent would have to ask for that and does not.
  `RobotShutdown`'s sleep-only plan stops an app too, so it parks through `RobotSleep` for the same reason.
  **The widget's app stop is left to it too (#173).**
  `RobotAppLauncher` sends its zero-pose `goto` only where the reset will not run,
  read off the handshake's status rather than a fresh request,
  and the snapshot it leaves says asleep.
  Power-off is safer but not safe:
  `Daemon.stop` unwires the free-slot hook and sets `is_shutting_down`, which stops a reset still in its debounce,
  but not one already moving when the stop arrives.
  The stop goes out two round trips after the slot clears — the stop's own re-read, then `daemon/stop` —
  which lands well inside the 1.5 s on any network the app is usable on,
  so that window is a sentence on `RobotSession.powerOff` rather than a wait.
- Wake/sleep are multi-step protocols, not single calls: `motors/set_mode/enabled` → 300 ms → `move/play/wake_up`;
  sleep reverses it (animation first, `set_mode/disabled` only after it finishes). The play routes never touch the
  motor mode — an asleep robot accepts them, plays the sound, and does not move.
  - **Sleeping does not stop the app either**, the same gap `daemon/stop` has. `set_mode/disabled` is a switch and
    the app manager is never told, so an app is still driving when the motors go and dies on its next command. Both
    the client's sleep and its power-off therefore stop the app first *and wait for the daemon to stop naming it* —
    a 200 from `stop-current-app` is not the app letting go (see the `stopping` section above), and parking on top
    of the return-to-zero the daemon runs on the app's behalf puts two motions on one robot,
    and before 1.14.0 the daemon runs both, because `play_move`'s guard never refuses. `RobotSession.releaseRunningApp` and
    `RobotAppRelease`.
- `daemon/start?wake_up=<bool>` returns a job id immediately and starts the backend in the background (409 while
  another job runs); poll `daemon/status` until `running`. With `wake_up=true` the daemon enables the motors itself.
  - **That flag is what lets a caller with no time wake a robot at all.** `motors/set_mode` is behind `get_backend`
    and 503s while the backend is down, so the wake protocol above cannot even begin there — but one accepted
    `start?wake_up=true` is the entire sequence, performed daemon-side, and the poll is only how you learn it
    finished. A client that has seconds rather than ninety asks and reports, it does not wait: `RobotPower.resume()`
    against `RobotSession.wake()`.
- **`daemon/stop?goto_sleep=<bool>` is the "Power off" of the official app, and it is the mirror image of start** —
  a job id at once, 409 while another job runs, poll `daemon/status` until `stopped`. What it stops is the *backend*;
  the daemon's own HTTP server stays up, which is what makes `daemon/start` the way back and why the connect gate can
  offer it. `state == error` is a finished stop too, not a reason to keep polling: `Daemon.stop` records a failed
  sleep that way and tears the backend down regardless, so the error belongs on screen (`backendFault` already reads
  `status.error`) rather than being reported as a timeout.
  - `goto_sleep=true` is a **more** careful shutdown than the client's own sleep protocol: `daemon.py` enables the
    motors, `await`s the animation, and only then disables them. `RobotPower.sleep()` never enables them first, so
    performing a client-side sleep beforehand adds nothing and delays the parking.
  - **It does not stop the running app.** `Daemon.stop` closes the JSON-RPC relay and the media server and never
    touches `app_manager`, so an app left running has its backend disappear underneath it. Same shape as the
    `reset-apps` guard: the client owns it, and `RobotSession.powerOff` stops the app first.
  - **It switches off the startup app's antenna touch (#152).**
    Since 1.9 the daemon starts the app set with `PUT /apps/startup-app` when an antenna is touched,
    and the watcher that notices reads the antennas through the backend:
    it lives on `app.state`, survives the stop, and idles while `daemon.backend is None`
    (`daemon/app/startup_app.py:237`), which is what `Daemon.stop` leaves behind (`daemon/daemon.py:604`).
    Read in 1.11.0, and `main` is unchanged.
    A sleeping robot still hears the touch — `wake_or_start_startup_app_if_idle` enables the motors, wakes it and
    starts the app — and a restarted backend hears it again, since the watcher was never cancelled.
    What `daemon/start` does **not** re-arm is the one-shot "start on the first wake-up" hook:
    only the lifespan passes `on_wake_up_callback`, so after a stop and a start only the antenna starts the app.
    Pollen's desktop app answers this by sleeping instead of stopping whenever a startup app is set
    (reachy-mini-desktop-app#291), and `PowerOffPlan` is that rule here:
    the Robot screen offers the teardown as a second choice, and the doors with nobody to ask —
    the Home Screen menu, `PowerOffRobotIntent` — only put the robot to sleep.
    Also: `PUT /apps/startup-app` on a stopped backend cancels the watcher that was there and arms none
    (`rearm_startup_app_watcher` returns early), and `daemon/start` does not arm one either —
    only a later `PUT` on a running backend, or a daemon restart, does.
- No MJPEG endpoint exists. Camera is WebRTC-only (signaling `ws://<host>:8443`, GStreamer webrtcsink, single H.264
  stream, Opus audio, STUN `stun.l.google.com:19302`).
  Through 1.10.0 that stream was pinned to Constrained Baseline 3.1 at a fixed 5 Mbps.
  From 1.11.0, on an image whose GStreamer allows it, webrtcsink drives `v4l2h264enc` itself (upstream #1392):
  the Constrained Baseline caps filter survives only on the fallback path,
  and the bitrate is no longer fixed, so expect the picture's quality to move with the network.
  The client sets no codec preference and takes whatever H.264 the offer carries.
- Daemon 1.9.0 is the minimum API version and 1.16.0 the tested baseline. Enforce
  `DaemonCompatibilityPolicy` during the first status handshake: reject older/different-major versions, warn for
  newer 1.x or unknown versions, and tolerate unknown JSON fields. See `docs/adr/0001-daemon-compatibility-and-lan-security.md`.
- The daemon has no authentication or encryption. v1 supports trusted private LAN/robot AP only; never imply that a
  client-side token adds security and never expose port 8000 publicly.
- 9 actuators: `body_rotation`, `stewart_1..6`, `left_antenna`, `right_antenna`. Safety limits are clamped server-side.
- `passive_joints` in the state stream is `null` unless the daemon was launched with `--kinematics-engine Placo`; the
  default `AnalyticalKinematics` never computes them and there is no API to switch engines. The 21 Stewart passive
  joints are therefore worked out client-side, for 3D visualization only. Upstream's `kinematics-wasm` crate describes
  the behavior to reproduce — read it as a specification, never as code to port.
- URDF + STL meshes are served by the daemon: `GET /api/kinematics/urdf` (a `{"urdf": "<xml>"}` object, ~250 KB) and
  `GET /api/kinematics/stl/{filename}` (raw bytes as `model/stl` — its docstring claiming to return a *path* is
  stale). The generated client cannot fetch the STL: it declares `application/json` for every response.
- `GET /api/kinematics/info` reports only `{"info": {"engine", "collision check"}}` — no joint names, no limits. Those
  live in the URDF alone.
- DoA angle (microphone direction of arrival) is in radians: 0 = left, π/2 = front/back, π = right.
- Speaker and microphone levels are `GET|POST /api/volume/{current,set}` and `/api/volume/microphone/{current,set}`,
  both `{"volume": 0…100}` in and `{volume, platform, device}` out. There is no separate "sensitivity" concept —
  microphone sensitivity *is* its input level. Wrapped as `AudioLevel`.
  - **Before 1.15.0 `POST /api/volume/set` plays a test sound on every accepted call** (it is in the route's own
    description). Send it once a slider gesture ends, never on each change, or the robot beeps continuously.
    1.15.0 removes the sound (#1325), and the slider is silent, as it is in Pollen's apps.
    `POST /api/volume/test-sound` is the way to hear a level, and the Audio section offers it.
  - Out-of-range values come back as 422, so both setters map `.unprocessableContent` explicitly.
  - On `sim-daemon` these routes drive the **host Mac's own** speaker and mic (`platform: Darwin`), not a robot.
    Note the level before testing and restore it after.
  - **A level is not a gain.** The daemon applies no software gain to anything it plays — a call, a move's music
    and an app's speech all reach one ALSA sink, and the mixer above is what these routes move. So the robot
    cannot play one source louder than another, and a call that drowns out the robot's own sounds is a source
    level rather than a limiter. `CameraSession.micVolume` is the only control over it. See
    `docs/research/audio.md` for the measurements.
- **The audio board's own DSP is `GET /api/audio/config/parameter/{name}` and `POST /api/audio/config/apply`.**
  An XMOS XVF3800 with four microphones, whose gain control, limiter, noise-suppression floors and echo canceller
  are named registers; `media/audio_control_utils.py` in the daemon holds the map. This is where noise suppression
  and microphone sensitivity actually live — `/api/volume/microphone/set` moves the ALSA input level and nothing
  else. `MicrophoneProfile` names three sets of registers; nothing else in this app writes them.
  - **An integer register cannot be written through this route at all.** The request body is typed `list[float]`,
    so an `int32` register reaches `struct.pack("i", 1.0)` and throws; the daemon counts a failure and answers
    `{"applied": false}`, and `verify: false` does not help because the write is what fails. It reads as success,
    because a readback of an unchanged register answers correctly. Measured register by register on firmware
    2.1.2 — every integer refused, every float took. `MicrophoneProfileTests` holds the constraint.
    Daemon 1.12.0 casts before packing (#1395), so integer registers are writable from that release.
    Keep the constraint until the minimum reaches it.
  - A write is global and outlives the session that made it. Whether it outlives a reboot is untested.
- **"First wake-up completed" is one robot-wide boolean, and only the data channel can read it.**
  Daemon 1.10.0 stores `first_wake_up_completed` in the same config file as the startup app
  (`daemon/startup_app_config.py`, pollen-robotics/reachy_mini#1340)
  and answers `get_first_wake_up` / `set_first_wake_up {is_completed}` in `process_command`,
  both echoing the command with the stored value under `is_completed`.
  Unset or malformed reads as `false`.
  A failed write is **not** an `error` reply: it answers `"status": "error"` with the value still on disk,
  so a caller compares what came back rather than trusting the request.
  Pollen's mobile app (0.11.2) reads it when a relay session goes live,
  keeps the robot asleep and runs its wizard while it is `false`,
  and writes `true` when the wizard ends, finished or skipped.
  - **No REST route exists on any daemon up to `main`** (551679d, 2026-09-30).
    The open desktop wizard (reachy-mini-desktop-app#225) calls `GET /api/first-wake-up/status`
    and falls back when it 404s — a route proposed and never merged, so do not code against its shape.
  - **`/ws/sdk` executes the command and answers nothing**, on `main` as much as on 1.11.0.
    `WSServer._handle_command` hands `process_command` a `send` that does nothing,
    so `set_first_wake_up` over the LAN socket really is stored, with no way to learn that it was,
    and `get_first_wake_up` has no answer to give.
    This app does not write it that way: an unconfirmable write to the robot's own state is worse than none.
  - **The LAN's way in is the robot's own WebRTC data channel.**
    `media_server.py` builds the `data` channel for every consumer peer, whichever signaling it arrived through,
    and hands its messages to `process_command` — so a peer on the robot's own `:8443` socket
    asks for the flag exactly as one from central does (`RemoteRobotLink(address:)`, #169).
    It costs a peer connection, which is why the session opens one only for a robot this device has not settled.
  - **A daemon before 1.10.0 answers an unknown command with `{"error": "Invalid command: …"}` and no `command`**,
    so a waiter keyed on the echo never matches and sits out the whole reply budget.
    Gate on the version (`predatesRelayCommands`), never on the reply.
  - **The session reads it during a connect, before the gate comes down, and writes it where the first run ends**
    (`RobotSession+FirstRun.swift`, #169).
    `false` sets `offersFirstRun`, and the root draws the first run in place of the shell;
    finishing or skipping it is the only write, and a disconnect halfway through leaves the robot new.
    Over the relay it is read on every connect.
    On the LAN it is read over the data channel above, bounded at eight seconds,
    and where that channel does not open this device's own record decides (`FirstRunRecordStore`):
    a robot it has never met, or one whose run it started and did not finish, is offered the run.
    A robot settled either way — marked by its flag, or seen through here — is never opened a channel for again.
    #157 wrote it after the first wake this app performed instead — the first run wakes the robot partway through,
    so that write would have ended the run's claim before its last step, and it is gone.
- **The data channel plays the daemon's test sound, under another name.**
  `POST /api/volume/test-sound` is `backend.play_sound("impatient1.wav")` and nothing else (`routers/volume.py`),
  and the data channel has carried `play_sound {file}` into that same method since 1.9.0 —
  checked at the `v1.9.0`, `v1.10.0`, `v1.11.0` tags and `main` —
  answering `{"status": "ok", "command": "play_sound"}`.
  So `RemoteRobotConnection` is a `TestSoundClient` (`RemoteRobotConnection+TestSound.swift`),
  and the relay's Test sound button plays the identical file.
  Like the route, the reply says nothing about whether anything was heard: without a media server it is a no-op.
- **The relay's state snapshot carries the head motors one by one from 1.10.0**, as `head_joint_positions` —
  seven values, body yaw first, the socket's `head_joints` under another name
  (`StateSnapshot` in `io/protocol.py`, added so a peer can check the pose motor by motor).
  `antennas` already is the two motor values, right then left.
  `RemoteStateSnapshot` maps it onto `RobotStateFrame.headJoints`,
  so the relayed twin now draws the measured cranks rather than solving them from the pose,
  and the first run's sleep-position check reads it (`SleepPosition`).
  A 1.9.x snapshot has no such field, and the check reads that as unavailable rather than out of place.

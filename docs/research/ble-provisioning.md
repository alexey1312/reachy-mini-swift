# Bluetooth provisioning and recovery — hardware checklist

Everything the app does over Bluetooth was written against `bluetooth_service.py` in daemon 1.9.0 (read from
`.venv-sim/lib/python3.12/site-packages/reachy_mini/`), against `StubBLETransport` and `FakeBLETransport`, and against
nothing else. **The robot's GATT service is Linux/BlueZ — no simulator can stand in for it**, and the iOS Simulator has
no Bluetooth at all. So none of this is confirmed until a real Wireless unit says so.

**Status: OPEN.** Nothing below has run against hardware yet.

This file is the tracker.
Issue #156 carried the same run and was closed on 2026-10-02 without one,
because nothing in it can be done without a Wireless unit at hand;
the three checks it added are under **Since daemon 1.10** below.
Record each measurement beside its box, the way `.claude/rules/daemon-api.md` records its own.

## Step 0 — the one that gates everything

The sealed `WIFI_CONNECT_ENC` payload runs to roughly 208–260 bytes. At the default iOS ATT MTU of 185 a single write
carries about 182. The robot's `WriteValue` ignores `options["offset"]`, so a value CoreBluetooth splits into ATT
prepare/execute writes arrives as _two separate commands_, not as one reassembled payload. If it does not fit, the
Bluetooth path cannot provision at all and the HTTP path through `reachy-mini-ap` becomes the only one.

The onboarding "Joining" screen prints both figures from the live link, so running setup once answers this:

- [ ] `maximumWriteValueLength(for: .withoutResponse)` — the single-packet budget the pump enforces.
- [ ] `maximumWriteValueLength(for: .withResponse)` — expected to read 512 on every iPhone. It is the maximum
      _attribute_ length, not what survives one packet, which is exactly the trap.
- [ ] A real join with a real password. `ECHO: <fragment>` or `ERROR: Invalid payload (expected JSON)` means the write
      was split and the fallback is mandatory. `OK: working` means it fits.

`RobotConnection` already implements `WiFiProvisioningTransport`, so the HTTP fallback is written and tested; what is
missing in that case is only the screen that sends the phone to the robot's access point first.

## Protocol behaviour to confirm

- [ ] Scanning filtered on the **status** service `…cdef3` finds the robot; filtering on the command service `…cdef0`
      finds nothing (the advertisement carries only the status service).
- [ ] No pairing prompt appears. The robot registers a `NoInputNoOutput` Just Works agent.
- [ ] Characteristics really are registered in reverse order — the client matches by UUID and must not care.
- [ ] `PING` answers on a **read**, with no notification. This contradicts upstream's own documentation and is what
      `BLECommandPump` is shaped around; if a notification does arrive, the pump's ack check still handles it.
- [ ] Three wrong codes lock the robot, the lockout survives a disconnect, and a correct code during the lockout is
      still refused (the robot does not even compare it).
- [ ] How many SSIDs `WIFI_SCAN` actually returns before the 180-byte cap bites. The "Other network…" row is designed
      around this being a small number.
- [ ] `JOURNAL_READ` above ~182 bytes. The robot slices its buffer at 480 characters and **empties what it hands
      over**, so whatever a read cannot carry is gone. Confirm how much is lost, and that `BLEJournalReader` still
      never emits a half line.
- [ ] A wrong Wi-Fi password: the robot comes back on `reachy-mini-ap` within about 60 s and the screen says so.
- [ ] A `kid` older than 600 s is refused as bad credentials and the single automatic retry with a fresh `WIFI_KEYEX`
      recovers it. This is the reason that retry exists.
- [ ] `…cdef7` equals `GET /api/daemon/hardware-id`, so the robot set up over Bluetooth is recognised when it appears
      on the LAN.
- [ ] `…cdef6` lists exactly the scripts in the robot's `commands/` directory, comma-and-space joined, `.sh` stripped.

## Since daemon 1.10

Written against the stubs like everything above, and added from #156.

- [ ] `SET_NAME <name>` on a 1.10+ robot renames it,
      and the new name is what `GET /api/daemon/status` and the relay report afterwards.
- [ ] `SET_NAME` on a 1.9.x robot comes back as `ECHO: SET_NAME <name>`,
      and onboarding says the name waits for Settings rather than reporting a failure.
- [ ] `UPDATE_CHECK PRE` offers the pre-release where plain `UPDATE_CHECK` does not,
      and `UPDATE_START PRE` installs that one.
- [ ] **A reconnect in the middle of the flow asks for the PIN again.**
      The daemon binds the PIN session to the connection that entered it
      (GHSA-993g-hgjh-whmf, merged 2026-09-30, and already in 1.11.0's `bluetooth_service.py`):
      `_on_central_disconnected` zeroes the session on any disconnect,
      and a `CMD_*` must come from the same device.
      `BLEPinSession.invalidate()` already assumes this,
      and `BLEProtocolTests` holds it against the stub
      ("reconnecting always needs the PIN again, even inside the 300 s window");
      what the robot does is the open half.
      Drop the link between the PIN and the Wi-Fi join, reconnect,
      and confirm `WIFI_CONNECT_ENC` answers `ERROR: Not connected. Please authenticate first.`
      until the PIN is entered again.

## Since daemon 1.14

Daemon 1.14.0 changes what a phone with a stale bond meets (pollen-robotics/reachy_mini#1520).
The agent now answers `RequestAuthorization`, and the service forgets every bonded peer that is not an input or audio
device each time it starts, so a phone's automatic re-pairing goes through.
Before it, BlueZ refused to pair again with a peer it held keys for, and only forgetting the robot on the phone helped.
An iOS app cannot remove a bond for the person, so on an older robot the way out is Settings → Bluetooth.
Pollen's mobile app shows a "Forget the old pairing" screen for it (reachy_mini_mobile_app#137), and has not run it on iOS.

This app calls that case a stale pairing.
`CoreBluetoothTransport.reportsStalePairing` reads three codes as one:
`CBError.peerRemovedPairingInformation` on a failed connection or a drop,
and `CBATTError.insufficientAuthentication` or `.insufficientEncryption` on a read, a write or a subscription.
The robot's GATT service asks for neither authentication nor encryption,
so on this link those two codes mean the old keys.
The transport fails every waiter with `BLETransportError.stalePairing`,
and the drop event carries it, so `BLELink.pairingIsStale` is set wherever it arrives.
Onboarding and the recovery console then show the steps in Settings in place of whatever step was on screen,
and "Try again" scans afresh, which clears the flag.
Which of the three codes iOS really sends is the open half.

- [ ] A stale bond on a 1.14 robot: setup connects with no step in Settings.
- [ ] A stale bond on a 1.13 robot: which code arrives, and in which callback.
      Expected: `peerRemovedPairingInformation` in `didDisconnectPeripheral` just after the connection,
      and the "This phone has an old pairing with the robot" screen in onboarding and in the recovery console.
      A code that is not one of the three shows the old system sentence instead, and needs a line in
      `reportsStalePairing`.
- [ ] Follow the four steps on that screen, tap "Try again", and the robot connects.
      The (i) row in Settings shows `ReachyMini`, or the name a 1.15 robot advertises.
- [ ] A factory robot on daemon 1.8.x, which is below `DaemonCompatibilityPolicy.minimumVersion`:
      the connect ends on `DaemonUpdateScreen`, and the update completes.
      Pollen reports that OS image v0.2.6 ships 1.8.2 and v0.2.7 ships 1.8.3, and that sign-in fails on them
      (reachy_mini_mobile_app#140).
- [ ] An update from 1.11 or older to 1.14 keeps the robot signed in, with no relink (#1519).

If the serial number label no longer matches the board, the PIN comes from `dfu-util -l` on the robot:
it is the last five digits of the `serial` field of the `Reachy Mini Audio DFU` lines (#1510).

## Since the Bluetooth hardening

Four more changes, written against the stubs and the daemon source only.

- **The robot's own hotspot is not offered.**
  `WiFiScanResult.joinable` drops `reachy-mini-ap` (`WiFiStatus.robotHotspotSSID`) from the Bluetooth scan,
  and `RobotConnection.scanNetworks` applies the same filter to `POST /wifi/scan_and_list` for Settings.
  The saved-network list in Settings is not filtered: it shows what the robot has stored.
- **A join waits for `wlan0`'s address.**
  `get_network_status` reads `CONNECTED` as soon as any interface other than the hotspot has an IPv4 address,
  so the mode can arrive before `wlan0` has its lease.
  `awaitJoin` now polls until `WiFiNetworkStatus.lanAddress` is there, inside the same 60 s budget,
  and takes the address from the same read.
  At the end of the budget a robot without `wlan0`'s address has not joined, and the join gives up.
  It can read `CONNECTED` all the same, because another interface such as `usb0` has an address,
  and then the mode says nothing about Wi-Fi.
  The budget stays at 60 s, so a wrong password still gives up after one minute.
  The characteristic refreshes only every 10 s (`update_network_status`), so the address can lag the lease by that much.
- **A switched-off radio parks the scan.**
  `startScan` throws only for `.unauthorized` and `.unsupported`.
  With the radio off it keeps `wantsScan`, and the scan starts on `.poweredOn`.
  The scan step already said to turn Bluetooth on and that the list fills in, and now that is true.
- **A saved network rejoins with an empty password.**
  The status characteristic carries no network names, so the network step sends `WIFI_STATUS`,
  which lists `known` only inside the PIN session (`_wifi_status`).
  The robot runs `nmcli connection up` for a connection it already has and ignores the password (`setup_wifi_connection`).
  A reply longer than one notification arrives cut, fails to decode, and the password is asked for again.
  A join that fails removes the network from the robot (`remove_connection`),
  so the link drops it from the list, and the next try asks for a password.

- [ ] Scan near a robot in hotspot mode, and near two robots: `reachy-mini-ap` is not in the list, in onboarding or in Settings.
- [ ] A real join: the handoff carries the robot's DHCP address, and the LAN client connects to it at once.
- [ ] Turn Bluetooth off, open onboarding, turn Bluetooth on from Control Centre: the list fills in with no tap.
      The same in the recovery console.
- [ ] Choose a network the robot has saved, leave the password empty, and send: the robot rejoins it.
      Choose one it has not saved: "Send to the robot" stays disabled until a password is typed.
- [ ] How long the `WIFI_STATUS` reply is with five saved networks, against the negotiated MTU.

## Changing the network from the recovery console

The recovery console moves a robot that is already set up to another network.
It is for a robot whose network changed, so the LAN cannot reach it.
After the PIN, the commands sheet shows a Network section:
the mode, the network by name, the address, the saved networks, and "Change network".
The change uses the onboarding join (`BLELink.join`), and no second path.
Written against the stubs and the daemon 1.15.1 source only.

- **`WIFI_STATUS` is the robot's own account, and the join now reads it on every poll.**
  It names the network (`connected`), reads `busy` while `nmcli` works, and carries the reason from `/wifi/error`.
  The status characteristic names no network, and it refreshes only every 10 s.
  So on a robot that is on network A, it reads `CONNECTED` with A's address after the join to B has started.
  Before this change, the join ended on the first poll with A's address.
  Now a reading that names the network must name B,
  and A's address counts only one refresh (10 s) after the robot first named B.
  Two networks on one router can give the robot the same address, and that is why the address is not refused for ever.
  A reading with no name, from a daemon that did not answer, makes a join only with an address that is not A's.
  At the end of the budget only a reading that names B makes a join, and then with no address:
  an address that did not count when it arrived counts no more for the time since.
  The mode alone is not a join, because the characteristic reads `CONNECTED` on A, and on `usb0` alone.
- **A failed join ends the wait at once.**
  The robot reads `busy` while it tries, and then its hotspot.
  A named reading that is not `busy` and not `wlan` ends the join when it carries an error,
  or when the robot read `busy` earlier in the same join.
  Before this change, a wrong password waited out the 60 s budget.
  Onboarding joins through the same wait, so a wrong password during setup also ends early,
  and a robot that was already on a network before setup is no longer read as joined at once.
- **A failed join does not put the robot back on the network it was on.**
  `connect_sealed` removes the connection it could not bring up and raises `Hotspot` (`wifi_config.py`).
  The network the robot left is still saved, so "Join the previous network again" sends it with an empty password.
  A failed return removes that network too, and the screen then offers no second return.
- **A cut `WIFI_STATUS` reply keeps the fields before the cut** (`WiFiStatusReply`).
  The robot writes `mode`, `connected`, `known` and `error` in that order (`_wifi_status`).
  So a cut reply keeps the mode and the network, drops the saved list, and keeps the start of the reason with "…".
  A cut in the middle of a multibyte character still fails the whole reply,
  because `BLEResponseParser` reads the notification as strict UTF-8.
- **In hotspot mode `connected` is `Hotspot`**, the hotspot's own connection.
  `known` leaves it out.
  The console shows no network and no address in that mode.
- **A script does not end the Wi-Fi session, and the console asks for the PIN after a script all the same.**
  `CMD_*` clears `self.connected`, a flag that only `CMD_*` reads.
  The Wi-Fi, update and name commands check `_is_authed`: the 300 s session, bound to the device that entered the PIN.
  The console drops to the locked stage after a script because the next script needs the PIN,
  and the Network section waits for the PIN too.
  It asks once too often, never once too few.
- **The PIN is asked for again when the robot ends the session.**
  After 300 s the robot answers `ERROR: Not connected. Please authenticate first.` to `WIFI_SCAN` and `WIFI_CONNECT_ENC`.
  `BLELink.note` then drops the local PIN mirror, the console goes back to the locked stage,
  and the Change network screen shows the code field above the network the reader chose.
  `WIFI_STATUS` never refuses, but outside the session it leaves the saved list out,
  so the console does not read it without the mirror.
- **The scan runs only when the reader asks.**
  The saved networks come first in the list, then what a scan found.
  The network the robot is on is left out, because joining it again changes nothing.

- [ ] A robot on network A, changed to network B over Bluetooth: the screen waits until the robot names B,
      and shows B's address. Note how long the join takes and how long the address lags.
- [ ] The same with two SSIDs on one router: the address stays the same, and arrives about 10 s after the join.
- [ ] A wrong password for B: the screen says the robot could not join well before the 60 s budget,
      and shows the robot's reason. Record the time, the reason text and the length of the reply.
- [ ] "Join the previous network again" after that failure: the robot is back on A with no password typed.
- [ ] `known` after the failure: B is gone from the saved networks.
- [ ] Wait 300 s after the PIN, then scan: the code field appears, and a scan after the code works.
- [ ] Run `CMD_HOTSPOT`, enter the code, and open the Network section: the mode reads "Its own hotspot".
- [ ] The Bluetooth link stays up through a change of network. The journal shows the `nmcli` lines meanwhile.

## Updating a factory robot during setup

A robot from the factory can run daemon 1.8.x.
That is below `DaemonCompatibilityPolicy.minimumVersion`,
so the connect gate refuses the robot once it is on the network.
The update needs the internet,
so onboarding asks for it straight after the Wi-Fi join, while the Bluetooth link is still up.
This is the update step (`OnboardingUpdateModel`, `BLELink+Update.swift`).
Written against the stubs and the daemon source only:
`bluetooth_service.py` at the v1.8.2, v1.8.3 and v1.9.0 tags, and 1.15.1 in `.venv-sim`.

- **The Bluetooth service has the three update commands from 1.8.2.**
  The v1.8.2 and v1.8.3 files are the same as v1.9.0's,
  with `UPDATE_CHECK`, `UPDATE_START`, `UPDATE_INFO` and the sealed Wi-Fi join.
  The service of 1.8.0 and 1.8.1 has none of them,
  so a robot on those cannot be set up over Bluetooth at all.
  Pollen reports that OS image v0.2.6 ships 1.8.2 and v0.2.7 ships 1.8.3.
- **All three need the PIN session, ack `OK: working`, and send the result as a notification.**
  - `UPDATE_CHECK` gives `{"available","current","latest"}`.
    `latest` is `"unknown"` when the robot cannot reach PyPI.
    While a job runs it gives `ERROR: Update in progress`.
  - `UPDATE_START` gives `OK: Update started <job_id>`,
    or `ERROR: No update available or already in progress`, `ERROR: Start failed` or `ERROR: Daemon unreachable`.
  - `UPDATE_INFO <job_id>` gives `{"status","lines","last"}`.
    The robot cuts `last` until the whole reply is 180 bytes or less, so the status survives a cut.
    After the restart it gives `ERROR: Daemon unreachable`, and then `ERROR: Unknown job`.
- **`PRE` goes out only when the app-wide pre-release switch is on.**
  A robot from before 1.10.0 echoes it.
  The step then asks the stable question, and the install asks the same one.
- **The step opens the PIN session again with the code entered on the same link.**
  An update takes 10 to 20 minutes, and the session lasts 300 s.
  A drop clears the code, and the robot clears its session too.
- **Bluetooth cannot confirm the end, and the link does not survive it.**
  The update ends with `systemctl restart reachy-mini-daemon`, which takes the job register with it.
  The new daemon runs `check_and_update_bluetooth_service` at every start.
  It copies its own `bluetooth_service.py` to `/bluetooth` when the file is different,
  and restarts `reachy-mini-bluetooth`.
  From 1.8.x to 1.15.1 the file is different, so the link drops.
  So the step confirms over HTTP, with the same handshake that a connect makes,
  at the address the join reported and then at `reachy-mini.local`.
  It passes over a robot whose hardware id is not the one this link read,
  and over a daemon with no hardware id.
  `UPDATE_CHECK` gives the version through the daemon's semver conversion (`1.15.1-rc.1`),
  and the handshake gives the package's own (`1.15.1rc1`), so the step converts before it compares.
  When Bluetooth saw the daemon go, three readings in a row, the same version is a final answer.
  One `Daemon unreachable` is not enough: the Bluetooth service can miss the daemon once while it installs.
  When the link dropped first, the old daemon can still be installing,
  so the step waits for a new version until the rest of the install budget and then its own budget (10 minutes) end.
  "Try again" after that asks the network again, because the link is gone.
- **The step is offered for every robot on a network.**
  A robot that is up to date and new enough goes straight on to the handoff,
  and so does a robot whose service echoes `UPDATE_CHECK`.
  Skip is offered when the update is not required, and when a required update cannot run.
  Then the gate offers the HTTP update in `DaemonUpdateScreen`.

- [ ] A factory robot on 1.8.2 or 1.8.3: setup joins it to Wi-Fi,
      the update step says that the robot needs a software update,
      "Update now" installs it, and the step ends on "Updated to 1.15.x".
      Record how long it takes, and how many `UPDATE_INFO` replies came before the link dropped.
- [ ] The same robot with the pre-release switch on: `UPDATE_CHECK PRE` comes back as `ECHO: UPDATE_CHECK PRE`,
      and the stable release is installed.
- [ ] The link drops after the restart.
      Record whether `UPDATE_INFO` read `Daemon unreachable` or `Unknown job` before the drop,
      and how long the daemon took to answer over HTTP.
- [ ] The installer's last line on screen changes while the robot installs.
      Check the length of the `UPDATE_INFO` reply against the negotiated MTU.
- [ ] More than 300 s after the PIN, the polls go on and no code is asked for.
- [ ] The phone on another network than the robot:
      the step says that it could not reach the robot, and Skip goes on to the handoff.
- [ ] After the update, the connect goes through the gate with no `DaemonUpdateScreen`.
- [ ] A robot already on 1.15.1: the step shows "Checking for updates…" for a moment, then "All set".

## Recovery scripts

Run them in this order. The first three are the way back; the last one is the one you cannot undo.

- [ ] `CMD_RESTART_DAEMON` — expect the GATT **write to report an error** even though the script ran: the handler
      returns `None` on success and the robot crashes encoding the reply. Verify by side effect in the journal.
      Confirm the PIN is required again afterwards (the handler clears its own flag in a `finally`).
- [ ] `CMD_HOTSPOT` — the robot leaves the network and raises `reachy-mini-ap`. This is the escape route; confirm it
      works **before** trying anything destructive.
- [ ] `CMD_WIFI_RESET` — every saved network except `Hotspot` is deleted.
- [ ] Confirm the Bluetooth link survives all of the above. `reachy-mini-bluetooth` is its own systemd unit and the
      scripts restart `reachy-mini-daemon`, so it should — the console assumes it.
- [ ] `CMD_SOFTWARE_RESET` — **last, once, and only after checking `/restore/venvs` exists on the robot.** About five
      minutes. Confirm the Bluetooth service keeps answering `PING` throughout (it lives in `/bluetooth`, outside the
      `/venvs` tree being erased) and that the daemon reappears in the journal at the end.

## Update surface

- [ ] A real update from one release back, 10–20 minutes. The socket closing is the completion signal — the daemon
      restarts before it can send a terminal `done`.
- [ ] `pre_release=true` offers a different version from `false`.
- [ ] `available_version: "unknown"` reproduces when the **robot** has no route to PyPI (block its WAN, not the
      phone's), and the app says the robot has no internet rather than that the check failed.

## Since daemon 1.15

Daemon 1.15.0 advertises the name the user gave the robot (pollen-robotics/reachy_mini#1558).
A robot that was never renamed keeps `ReachyMini`.
The name travels in the scan response and is cut to 29 bytes,
and the adapter alias follows it, because iOS caches the GAP name after a connection.
`CoreBluetoothTransport.merging` keeps the last advertised name across a sighting that carries none,
so the scan list shows the name and does not fall back to the default between two packets.
Only a robot can show whether iOS delivers the scan response often enough for that.

- [ ] A renamed 1.15 robot: the onboarding scan list shows its name, and the name does not flicker.
- [ ] A rename over Bluetooth (`SET_NAME`) while the list is open: the new name appears after the disconnect.
- [ ] A 29-byte name: the row shows all of it (`Onboarding — two renamed robots found` covers the layout).
- [ ] Two robots nobody renamed: both rows read `ReachyMini`, in a stable order.

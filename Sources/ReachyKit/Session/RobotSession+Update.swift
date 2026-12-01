import Foundation

/// The daemon's self-update surface, reached through the session so the UI never
/// builds a URL of its own.
///
/// Deliberately not guarded by `assertSupportedDaemon()`: updating is precisely what
/// an unsupported daemon is for. ADR 0001 bars the *command* surface, and version
/// negotiation is not part of it.
///
/// Two transports carry it. The LAN uses `/update/*`, which only a robot that runs
/// with `--wireless-version` mounts. The relay uses `start_update` on the data channel
/// (`RelayDaemonUpdateClient`), for a robot that central lists as a Wireless.
public extension RobotSession {
    /// True for the whole of ``reconnectAfterUpdate(timeout:pollInterval:)``, between
    /// attempts too. The first attempt replaces the update screen, and its claim on the
    /// display went with it, so the connect gate holds the display on with this.
    var isReconnectingAfterUpdate: Bool {
        updateReconnectCount > 0
    }

    /// The first daemon that takes `start_update` over the data channel
    /// (pollen-robotics/reachy_mini#1208).
    nonisolated static let relayUpdateFloor = "1.8.2"

    /// How long the session waits for a relayed robot to come back after its update.
    /// Longer than the LAN's 120 s: the robot also has to register with central again,
    /// and the camera has to ask for a session.
    nonisolated static let relayRestartBudget: Duration = .seconds(240)

    /// False on a Lite robot, which never mounts `/update/*` and which the relay refuses.
    var canUpdateDaemon: Bool {
        (client is any DaemonUpdateClient && supportsWirelessFeatures) || canUpdateOverRelay
    }

    /// Whether this session would update the robot over the relay rather than `/update/*`.
    var updatesOverRelay: Bool {
        client is any RelayDaemonUpdateClient
    }

    /// Whether the relay can update this robot: a Wireless, as central lists it, on a
    /// daemon known to take `start_update`. Not `supportsWirelessFeatures`: the relayed
    /// status says `wireless_version: false`, because Wi-Fi and maintenance stay on the LAN.
    var canUpdateOverRelay: Bool {
        guard let relay = client as? any RelayDaemonUpdateClient, relay.isWirelessRobot else { return false }
        return DaemonCompatibilityPolicy.isKnownAtLeast(Self.relayUpdateFloor, reported: lastStatus?.version)
    }

    /// A Wireless over the relay that cannot update itself: its daemon predates
    /// `start_update`, or did not say which version it runs. Only a reflash with the
    /// Reachy Mini Flasher brings it up to date, which is what Pollen's mobile app says too.
    var needsFlasher: Bool {
        guard let relay = client as? any RelayDaemonUpdateClient, relay.isWirelessRobot else { return false }
        return !canUpdateOverRelay
    }

    /// Whether the beta channel is open to this robot. Closed below 1.10.0
    /// (``refusesPreReleaseUpdates``), and over the relay, which offers stable releases
    /// only in this first version.
    var offersPreReleaseUpdates: Bool {
        !refusesPreReleaseUpdates && !updatesOverRelay
    }

    /// Asks the stable question wherever the daemon would answer the beta one wrongly.
    ///
    /// `preRelease` comes from an app-wide setting, so a beta picked for a newer robot
    /// arrives here for every robot after it — and below 1.10.0 it buys a false "up to
    /// date" and a 400 from `/update/start` (``refusesPreReleaseUpdates``). Narrowed
    /// here rather than at either screen: the gate lived on the settings card alone,
    /// and the one screen only such a daemon reaches kept sending it (#153).
    func availableUpdate(preRelease: Bool) async throws -> DaemonUpdateAvailability {
        let preRelease = updateChannel(preRelease)
        return try await withUpdateClient { try await $0.availableUpdate(preRelease: preRelease) }
    }

    /// Returns the job id whose log `updateLog(jobID:)` streams. The channel is
    /// narrowed as in ``availableUpdate(preRelease:)``, so the install is the release
    /// the check offered.
    func startUpdate(preRelease: Bool) async throws -> String {
        let preRelease = updateChannel(preRelease)
        return try await withUpdateClient { try await $0.startUpdate(preRelease: preRelease) }
    }

    /// What the job register says about an update in flight.
    ///
    /// Never a success signal — see ``reconnectAfterUpdate(timeout:pollInterval:)``
    /// for why the register cannot survive to report one. It answers the other
    /// question: whether the job is still running.
    func updateInfo(jobID: String) async throws -> DaemonUpdateJob {
        try await withUpdateClient { try await $0.updateInfo(jobID: jobID) }
    }

    /// The job's log: `/update/ws/logs` on the LAN, the `update_progress` frames over the relay.
    func updateLog(jobID: String) throws -> AsyncStream<UpdateLogEvent> {
        if let relay = client as? any RelayDaemonUpdateClient {
            return Self.relayUpdateLog(of: jobID, from: relay)
        }
        guard let address else { throw ReachyKitError.notConnected }
        return try JobLogStreamClient.daemonUpdate(address: address, jobID: jobID).events()
    }

    /// Waits out the `systemctl restart` an update ends with and reports the version
    /// the daemon came back on.
    ///
    /// This is the only honest completion signal: the restart kills the process — and
    /// the in-memory job register with it — before the terminal `done` frame is ever
    /// written, so neither the socket nor `/update/info` can confirm success. `nil`
    /// means the daemon never answered again.
    ///
    /// Over the relay there is no address to dial again: the session waits for the data
    /// channel instead, for up to ``relayRestartBudget``, and then connects through
    /// `connect(using:)` with the client it already holds.
    func reconnectAfterUpdate(
        timeout: Duration = .seconds(120),
        pollInterval: Duration = .seconds(3)
    ) async -> String? {
        updateReconnectCount += 1
        defer { updateReconnectCount -= 1 }
        if let client, let relay = client as? any RelayDaemonUpdateClient {
            return await reconnectOverRelay(client: client, relay: relay, within: Self.relayRestartBudget)
        }
        guard let address else { return nil }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: pollInterval)
            if await connect(to: address), let version = lastStatus?.version {
                return version
            }
            // A halted attempt still read the status, so an update that landed but
            // stayed below the baseline reports its real version rather than nothing.
            if case .connecting(.needsDaemonUpdate) = phase, let version = lastStatus?.version {
                return version
            }
        }
        return nil
    }
}

extension RobotSession {
    func updateChannel(_ preRelease: Bool) -> Bool {
        preRelease && offersPreReleaseUpdates
    }

    func withUpdateClient<T>(_ call: (any DaemonUpdateClient) async throws -> T) async throws -> T {
        guard let client else { throw ReachyKitError.notConnected }
        guard let updateClient = client as? any DaemonUpdateClient else {
            throw ReachyKitError.wirelessFeaturesUnavailable
        }
        return try await call(updateClient)
    }

    /// Waits for the channel, then the normal connect: the handshake reads the new
    /// version, because the client forgot the old one.
    func reconnectOverRelay(
        client: any RobotAPIClient,
        relay: any RelayDaemonUpdateClient,
        within budget: Duration
    ) async -> String? {
        guard await relay.awaitReturn(within: budget) else {
            await relay.noteReturn(version: nil)
            return nil
        }
        let version: String? = if await connect(using: client) {
            lastStatus?.version
        } else if case .connecting(.needsDaemonUpdate) = phase {
            // Still below this app's floor, and the version is the real one.
            lastStatus?.version
        } else {
            nil
        }
        await relay.noteReturn(version: version)
        return version
    }

    /// The model takes its log synchronously and the client is an actor, so this
    /// forwards one into the other. `makeStream`, not the builder: a closure that keeps
    /// its escaping continuation is the shape that hangs the compiler.
    nonisolated static func relayUpdateLog(
        of jobID: String,
        from relay: any RelayDaemonUpdateClient
    ) -> AsyncStream<UpdateLogEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: UpdateLogEvent.self)
        let forwarding = Task {
            for await event in await relay.updateLog(jobID: jobID) {
                continuation.yield(event)
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in forwarding.cancel() }
        return stream
    }
}

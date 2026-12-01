import Foundation
@testable import ReachyKit
import ReachyTestSupport
import Testing

/// What the robot's update over the relay writes down and asks for. Actors, because the
/// connection calls both from its own isolation.
actor RelayUpdateNoteLog {
    private(set) var notes: [String] = []
    private(set) var restartBudgets: [Duration] = []

    func add(_ note: String) {
        notes.append(note)
    }

    func expectRestart(_ budget: Duration) {
        restartBudgets.append(budget)
    }
}

/// The robot's own update over the data channel: `start_update` and its `update_progress`
/// frames, in the shapes `daemon/daemon.py` and `io/protocol.py` give at v1.15.1.
@Suite("Robot update over the relay", .timeLimit(.minutes(1)))
struct RemoteRobotUpdateTests {
    static let version = #"{"version": "1.14.0", "client_hello": false}"#
    static let hardwareID = #"{"hardware_id": "a1b2c3d4e5f60718"}"#
    static let accepted = #"{"status": "ok", "command": "start_update"}"#

    static func progress(_ line: String) -> String {
        #"{"type": "update_progress", "status": "in_progress", "line": "\#(line)"}"#
    }

    /// PyPI's shape, cut to the fields the check reads.
    static func index(info: String = "1.15.1", releases: [String: Bool] = [:]) -> String {
        let listed = releases.map { version, yanked in #""\#(version)": [{"yanked": \#(yanked)}]"# }
        return #"{"info": {"version": "\#(info)"}, "releases": {\#(listed.joined(separator: ","))}}"#
    }

    static func pypi(_ json: String = RemoteRobotUpdateTests.index(), status: Int = 200) -> URLSession {
        StubURLProtocol.makeSession(["/pypi/reachy-mini/json": .init(statusCode: status, json: json)])
    }

    func connection(
        _ channel: FakeDataChannel,
        transport: CentralRobot.Transport? = .wifi,
        pypi: URLSession = RemoteRobotUpdateTests.pypi(),
        log: RelayUpdateNoteLog = RelayUpdateNoteLog()
    ) -> RemoteRobotConnection {
        RemoteRobotConnection(
            channel: channel,
            // Short, because `get_state` is not scripted and nothing here waits on it.
            timeout: .milliseconds(500),
            transport: transport,
            updateSupport: RelayUpdateSupport(
                releases: PyPIReleases(session: pypi),
                note: { await log.add($0) },
                expectRestart: { await log.expectRestart($0) },
                channelWatchInterval: .milliseconds(10)
            )
        )
    }

    static func channel(start reply: String? = RemoteRobotUpdateTests.accepted) -> FakeDataChannel {
        var replies = ["get_version": version, "get_hardware_id": hardwareID]
        replies["start_update"] = reply
        return FakeDataChannel(replies: replies)
    }

    /// Collects a log stream to its end.
    static func events(_ stream: AsyncStream<UpdateLogEvent>) async -> [UpdateLogEvent] {
        var events: [UpdateLogEvent] = []
        for await event in stream {
            events.append(event)
        }
        return events
    }

    // MARK: - The check

    @Test("the check compares a fresh version with PyPI's newest stable release")
    func checksAgainstPyPI() async throws {
        let channel = Self.channel()
        let connection = connection(channel)
        // The session's own handshake caches 1.14.0 first.
        _ = try await connection.identity()
        channel.setReply(#"{"version": "1.15.1"}"#, for: "get_version")

        let availability = try await connection.availableUpdate(preRelease: false)

        #expect(availability == .upToDate(current: "1.15.1"))
    }

    @Test("an older robot is offered PyPI's newest stable release")
    func offersTheNewestStable() async throws {
        let log = RelayUpdateNoteLog()
        let connection = connection(Self.channel(), log: log)

        let availability = try await connection.availableUpdate(preRelease: true)

        #expect(availability == .available(current: "1.14.0", latest: "1.15.1"))
        #expect(await log.notes.contains { $0.contains("1.14.0") && $0.contains("1.15.1") })
    }

    /// A Lite robot answers "start_update is only supported on Reachy Mini Wireless", so
    /// nothing is sent to it, and nothing is asked of PyPI either.
    @Test("a Lite robot over the relay is refused before anything is sent")
    func refusesALiteRobot() async {
        let channel = Self.channel()
        let pypi = Self.pypi()
        let connection = connection(channel, transport: .usb, pypi: pypi)

        await #expect(throws: ReachyKitError.wirelessFeaturesUnavailable) {
            _ = try await connection.availableUpdate(preRelease: false)
        }
        await #expect(throws: ReachyKitError.wirelessFeaturesUnavailable) {
            _ = try await connection.startUpdate(preRelease: false)
        }
        #expect(channel.sent.isEmpty)
        #expect(StubURLProtocol.requests(for: pypi).isEmpty)
        #expect(!connection.isWirelessRobot)
    }

    // MARK: - The start

    /// The job's thread starts before the ack goes out, so its first line can arrive
    /// first. Here it does, and the line is still in the log: the subscription came first.
    @Test("the update listens before it starts")
    func subscribesBeforeTheStart() async throws {
        let channel = Self.channel(start: nil)
        let connection = connection(channel)

        async let started = connection.startUpdate(preRelease: false)
        await waitUntil("start_update is sent") { channel.sent.contains { $0.contains("start_update") } }
        channel.emit(Self.progress("Updating daemon venv..."))
        channel.emit(Self.accepted)
        let jobID = try await started

        let log = await connection.updateLog(jobID: jobID)
        channel.emit(Self.progress("Successfully installed reachy-mini-1.15.1"))
        await waitUntil("both lines are recorded") {
            await (try? connection.updateInfo(jobID: jobID).logs.count) == 2
        }
        channel.close()
        channel.losePeer()

        #expect(await Self.events(log) == [
            .line("Updating daemon venv..."),
            .line("Successfully installed reachy-mini-1.15.1"),
            .closed,
        ])
    }

    /// The first version offers stable releases only, so the switch does not reach the wire.
    @Test("start_update asks for the stable release whatever it is handed")
    func sendsStableOnly() async throws {
        let channel = Self.channel()
        let connection = connection(channel)

        _ = try await connection.startUpdate(preRelease: true)

        let command = try #require(channel.sent.first { $0.contains("start_update") })
        let payload = try JSONSerialization.jsonObject(with: Data(command.utf8)) as? [String: Any]
        #expect(payload?["pre_release"] as? Bool == false)
    }

    /// The daemon checks PyPI again and refuses with its own words. They are what the
    /// owner reads: this device's check only offered the button.
    @Test("the robot's refusal stays the truth")
    func passesTheRefusalOn() async {
        let log = RelayUpdateNoteLog()
        let channel = Self.channel(start: #"{"error": "No update available", "command": "start_update"}"#)
        let connection = connection(channel, log: log)

        await #expect(throws: RemoteControlChannel.Failure.robot("No update available")) {
            _ = try await connection.startUpdate(preRelease: false)
        }
        #expect(await log.notes.contains { $0.contains("No update available") })
    }

    // MARK: - The job

    /// From 1.13.0 the robot ends the session with `robot_stopping`, and the camera closes
    /// the channel. That is the restart, which the model reads as the end of an update.
    @Test("the channel closing ends the log and reads as the restart")
    func closedChannelIsTheRestart() async throws {
        let log = RelayUpdateNoteLog()
        let channel = Self.channel()
        let connection = connection(channel, log: log)
        let jobID = try await connection.startUpdate(preRelease: false)
        let stream = await connection.updateLog(jobID: jobID)

        channel.emit(Self.progress("Updating apps_venv SDK..."))
        await waitUntil("the line is recorded") {
            await (try? connection.updateInfo(jobID: jobID).logs) == ["Updating apps_venv SDK..."]
        }
        // The end of the stream alone: a lost peer as well would race it to the note.
        channel.close()

        #expect(await Self.events(stream) == [.line("Updating apps_venv SDK..."), .closed])
        await #expect(throws: RemoteControlChannel.Failure.closed) {
            _ = try await connection.updateInfo(jobID: jobID)
        }
        await waitUntil("the restart is written down") {
            await log.notes.contains { $0.contains("closed during the update") }
        }
    }

    /// Before 1.13.0 the robot says nothing as it stops: the peer fails, and the camera
    /// replaces it. The channel stays, empty, and the watch is what notices.
    @Test("a lost peer during the update reads as the restart")
    func lostPeerIsTheRestart() async throws {
        let channel = Self.channel()
        let connection = connection(channel)
        let jobID = try await connection.startUpdate(preRelease: false)
        let stream = await connection.updateLog(jobID: jobID)

        channel.losePeer()

        #expect(await Self.events(stream) == [.closed])
        await #expect(throws: RemoteControlChannel.Failure.closed) {
            _ = try await connection.updateInfo(jobID: jobID)
        }
    }

    /// A gap that a network drop makes looks the same at first. A line of the same job
    /// after it proves that the daemon did not restart.
    @Test("a line after a lost peer says the job still runs")
    func lineAfterTheGapKeepsTheJob() async throws {
        let channel = Self.channel()
        let connection = connection(channel)
        let jobID = try await connection.startUpdate(preRelease: false)
        channel.losePeer()
        await #expect(throws: RemoteControlChannel.Failure.closed) {
            _ = try await connection.updateInfo(jobID: jobID)
        }

        channel.regainPeer()
        channel.emit(Self.progress("Collecting reachy-mini"))

        await waitUntil("the job reads as running again") {
            await (try? connection.updateInfo(jobID: jobID).status) == .inProgress
        }
    }

    @Test("a failed frame ends the job as failed, with the robot's words in the log")
    func failedFrameEndsTheJob() async throws {
        let log = RelayUpdateNoteLog()
        let channel = Self.channel()
        let connection = connection(channel, log: log)
        let jobID = try await connection.startUpdate(preRelease: false)
        let stream = await connection.updateLog(jobID: jobID)

        channel.emit(#"{"type": "update_progress", "status": "failed", "error": "pip install failed"}"#)

        #expect(await Self.events(stream) == [.line("pip install failed"), .status(.failed), .closed])
        let job = try await connection.updateInfo(jobID: jobID)
        #expect(job.status == .failed)
        await waitUntil("the failure is written down") {
            await log.notes.contains { $0.contains("pip install failed") }
        }
    }

    @Test("an id this device did not make is refused")
    func refusesAnUnknownJob() async {
        let connection = connection(Self.channel())

        await #expect(throws: ReachyKitError.self) {
            _ = try await connection.updateInfo(jobID: "somebody-else")
        }
        #expect(await Self.events(connection.updateLog(jobID: "somebody-else")) == [.closed])
    }

    // MARK: - The return

    /// The camera keeps probing past its limit, the wait ends when a new peer's channel is
    /// attached, and the next handshake asks the robot for its version again.
    @Test("the return waits for the channel, extends the camera and forgets the version")
    func returnWaitsForTheChannel() async throws {
        let log = RelayUpdateNoteLog()
        let channel = Self.channel()
        let connection = connection(channel, log: log)
        _ = try await connection.identity()
        channel.losePeer()

        async let back = connection.awaitReturn(within: .seconds(30))
        await waitUntil("the camera is told") { await log.restartBudgets == [.seconds(30)] }
        channel.setReply(#"{"version": "1.15.1"}"#, for: "get_version")
        channel.regainPeer()

        #expect(await back)
        #expect(try await connection.identity().version == "1.15.1")
    }

    @Test("the return gives up when the channel stays closed")
    func returnGivesUp() async {
        let log = RelayUpdateNoteLog()
        let channel = Self.channel()
        let connection = connection(channel, log: log)
        channel.losePeer()

        #expect(await connection.awaitReturn(within: .milliseconds(50)) == false)
        #expect(await log.notes.contains { $0.contains("did not come back") })
    }
}

private func waitUntil(
    _ description: String,
    timeout: Duration = .seconds(10),
    _ condition: () async -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting until \(description)", sourceLocation: sourceLocation)
}

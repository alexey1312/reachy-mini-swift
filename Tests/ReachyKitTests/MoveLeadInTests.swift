import Foundation
@testable import ReachyKit
import ReachyTestSupport
import Testing

/// The walk to a move's first frame, which is what keeps the robot from snapping
/// into a dance.
@MainActor
@Suite("Move lead-in", .timeLimit(.minutes(1)))
struct MoveLeadInTests {
    private func session(_ client: MoveRobotClient, leadIn: TimeInterval) async throws -> RobotSession {
        client.walksToStart = true
        client.walkDuration = .seconds(leadIn)
        var configuration = RobotSession.Configuration()
        configuration.pollInterval = .seconds(60)
        configuration.movePollInterval = .seconds(5)
        configuration.leadInDuration = leadIn
        let playbacks = try MovePlaybackStore(
            defaults: #require(UserDefaults(suiteName: "MoveLeadInTests.\(UUID().uuidString)"))
        )
        let session = RobotSession(configuration: configuration, playbacks: playbacks) { _ in client }
        #expect(await session.connect(to: .init(host: "127.0.0.1")))
        await waitUntil(client.runningReads >= 1)
        return session
    }

    private func waitUntil(_ condition: @autoclosure () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - The order

    @Test("the robot walks to the first frame, and the play waits for the walk to end")
    func walkThenPlay() async throws {
        let client = MoveRobotClient()
        let session = try await session(client, leadIn: 0.3)
        let start = ContinuousClock.now

        try await session.playMove(dataset: "library", move: "wave")

        #expect(client.events == ["walk:wave", "play:library:wave"])
        #expect(ContinuousClock.now - start >= .seconds(0.3))
        #expect(session.currentMove?.uuid == "move-1")
        #expect(!session.isStartingMove)
        session.disconnect()
    }

    @Test("the old move is stopped before the walk")
    func floorIsClearedFirst() async throws {
        let client = MoveRobotClient()
        let session = try await session(client, leadIn: 0.1)
        client.startElsewhere("widget-move")

        try await session.playMove(dataset: "library", move: "wave")

        #expect(client.events == ["stop:widget-move", "sound", "walk:wave", "play:library:wave"])
        session.disconnect()
    }

    // MARK: - Stop

    @Test("Stop during the walk ends it, parks the robot, and the play is never sent")
    func stopDuringTheWalk() async throws {
        let client = MoveRobotClient()
        let session = try await session(client, leadIn: 30)
        let play = Task { try await session.playMove(dataset: "library", move: "wave") }
        await waitUntil(session.currentMove?.move == "wave")

        let failures = await session.stopMove()

        #expect(failures.isEmpty)
        await #expect(throws: CancellationError.self) { try await play.value }
        #expect(client.events.contains("stop:walk-wave"))
        #expect(!client.events.contains("play:library:wave"))
        #expect(client.gotoNeutralCalls == 1)
        #expect(session.currentMove == nil)
        session.disconnect()
    }

    /// The daemon starts the move before its reply arrives, so a Stop in between has
    /// to end a move whose uuid nobody on this side has yet.
    @Test("Stop while the play is on its way ends the move that starts")
    func stopDuringThePlayRequest() async throws {
        let client = MoveRobotClient()
        client.playReplyDelay = .milliseconds(300)
        let session = try await session(client, leadIn: 0.1)
        let play = Task { try await session.playMove(dataset: "library", move: "wave") }
        await waitUntil(client.events.contains("play:library:wave"))

        let failures = await session.stopMove()

        #expect(failures.isEmpty)
        await #expect(throws: CancellationError.self) { try await play.value }
        let stop = try #require(client.events.firstIndex(of: "stop:move-1"))
        let park = try #require(client.events.firstIndex { $0.hasPrefix("goto:") })
        #expect(stop < park)
        #expect(session.currentMove == nil)
        session.disconnect()
    }

    @Test("a walk stopped from another device is not followed by the play")
    func stoppedFromElsewhere() async throws {
        let client = MoveRobotClient()
        let session = try await session(client, leadIn: 30)
        let play = Task { try await session.playMove(dataset: "library", move: "wave") }
        await waitUntil(session.currentMove?.move == "wave")
        // The wait has to see the walk once, or a gone one reads as refused.
        let reads = client.runningReads
        await waitUntil(client.runningReads > reads + 1)
        client.finishMove()

        await #expect(throws: CancellationError.self) { try await play.value }

        #expect(!client.events.contains("play:library:wave"))
        #expect(session.moveActivity == nil)
        session.disconnect()
    }

    @Test("a disconnect during the walk sends no play")
    func disconnectDuringTheWalk() async throws {
        let client = MoveRobotClient()
        let session = try await session(client, leadIn: 0.3)
        let play = Task { try await session.playMove(dataset: "library", move: "wave") }
        await waitUntil(session.currentMove?.move == "wave")

        session.disconnect()

        await #expect(throws: CancellationError.self) { try await play.value }
        #expect(!client.events.contains("play:library:wave"))
        #expect(!session.isStartingMove)
    }

    // MARK: - Failures

    /// From 1.14.0 the slot refuses the walk like any other move.
    @Test("a walk the robot refused is a busy robot")
    func refusedWalk() async throws {
        let client = MoveRobotClient()
        client.refusesWalk = true
        let session = try await session(client, leadIn: 30)

        await #expect(throws: ReachyKitError.moveBusy) {
            try await session.playMove(dataset: "library", move: "wave")
        }

        #expect(!client.events.contains("play:library:wave"))
        #expect(session.moveActivity == nil)
        session.disconnect()
    }

    @Test("a play that timed out after its walk is adopted")
    func timedOutPlayIsAdopted() async throws {
        let client = MoveRobotClient()
        client.playTimeout = .afterStarting
        let session = try await session(client, leadIn: 0.1)

        try await session.playMove(dataset: "library", move: "wave")

        #expect(session.currentMove?.uuid == "move-1")
        session.disconnect()
    }

    @Test("a play that failed leaves no move on screen")
    func failedPlayClearsTheScreen() async throws {
        let client = MoveRobotClient()
        client.playTimeout = .beforeStarting
        let session = try await session(client, leadIn: 0.1)

        await #expect(throws: URLError.self) {
            try await session.playMove(dataset: "library", move: "wave")
        }

        #expect(session.moveActivity == nil)
        #expect(!session.isStartingMove)
        session.disconnect()
    }

    /// The app coming back to the foreground re-reads the list. A walk that is over is
    /// not a dance that ended, and parking here would run beside the play.
    @Test("a refresh during the walk does not park the robot")
    func refreshDuringTheWalk() async throws {
        let client = MoveRobotClient()
        client.playReplyDelay = .milliseconds(300)
        let session = try await session(client, leadIn: 0.1)
        let play = Task { try await session.playMove(dataset: "library", move: "wave") }
        await waitUntil(client.events.contains("play:library:wave"))

        await session.refreshMoveActivity()
        try await play.value

        #expect(client.gotoNeutralCalls == 0)
        #expect(session.currentMove?.uuid == "move-1")
        session.disconnect()
    }

    // MARK: - The poses

    @Test("every row of the table is a pose the robot can take")
    func tableParses() {
        #expect(MoveStartPose.table.count == 3)
        for (dataset, rows) in MoveStartPose.table {
            for row in rows.split(separator: "\n") {
                let fields = row.split(separator: " ")
                #expect(fields.count == 10, "\(dataset): \(row)")
                #expect(fields.dropFirst().allSatisfy { Double($0) != nil }, "\(dataset): \(row)")
            }
        }
    }

    @Test("a known move has its own first frame, and an unknown one the neutral pose")
    func poseLookup() {
        let pose = MoveStartPose.of(dataset: "pollen-robotics/reachy-mini-dances-library", move: "side_glance_flick")
        #expect(pose == MoveStartPose(yaw: 0.771, antennas: [-0.519, 0.519]))
        #expect(MoveStartPose.of(dataset: "pollen-robotics/reachy-mini-dances-library", move: "new") == .neutral)
        #expect(MoveStartPose.of(dataset: "someone/else", move: "side_glance_flick") == .neutral)
    }

    // MARK: - The relay

    @Test("the relay sends the lead-in inside the play, and no walk of its own")
    func relayCarriesTheLeadIn() async throws {
        let channel = FakeDataChannel(replies: [
            "play_recorded_move": #"{"command":"play_recorded_move","status":"ok"}"#,
        ])
        let connection = RemoteRobotConnection(channel: channel, timeout: .seconds(2))

        #expect(try await connection.gotoStart(dataset: "library", move: "happy", duration: 1) == nil)
        _ = try await connection.playMove(dataset: "library", move: "happy")

        let sent = try #require(channel.sent.first { $0.contains("play_recorded_move") })
        let payload = try #require(JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any])
        #expect(payload["initial_goto_duration"] as? Double == MoveLeadIn.duration)
    }
}

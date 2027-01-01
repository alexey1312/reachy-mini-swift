import Foundation
@testable import ReachyKit
import ReachySimulator
import ReachyTestSupport
import Testing

/// The motions of the check on a real `RobotSession`, over the in-process simulator, and
/// the wire form of a pose on both transports.
@MainActor
@Suite("Robot check motions", .serialized)
struct RobotCheckMotionTests {
    private static func session(
        tick: Duration = .milliseconds(20)
    ) async throws -> (RobotSession, SimulatedRobotClient) {
        var configuration = RobotSession.Configuration()
        configuration.movePollInterval = .milliseconds(5)
        configuration.pollInterval = .milliseconds(20)
        let defaults = try #require(UserDefaults(suiteName: "RobotCheckMotion"))
        let session = RobotSession(
            configuration: configuration,
            playbacks: MovePlaybackStore(defaults: defaults)
        ) { _ in
            throw ReachyKitError.notConnected
        }
        session.knownRobots = KnownRobotStore(defaults: defaults)
        let client = try #require(SimulatedRobotClient(tick: tick))
        #expect(await session.connect(simulating: client))
        return (session, client)
    }

    @Test("a check of a sleeping robot wakes it, walks it and puts it to sleep")
    func wholeSequence() async throws {
        let (session, client) = try await Self.session()
        defer { client.shutDown() }
        #expect(!session.isAwake)
        #expect(await session.walkForCheck(to: .zeroPose, duration: 0.1) == .refused(.asleep))
        #expect(await session.wakeForCheck() == .done(reading: nil))
        #expect(session.isAwake)
        #expect(await session.walkForCheck(to: MotorProbe.targets[0], duration: 0.1) == .done(reading: nil))
        #expect(session.moveActivity == nil)
        let pose = try #require(await session.currentPose())
        #expect(abs(pose.bodyYaw - MotorProbe.targets[0].bodyYaw) < 0.02)
        #expect(await session.sleepAfterCheck() == .done(reading: nil))
        #expect(!session.isAwake)
    }

    @Test("a walk of somebody else keeps the robot")
    func otherWalk() async throws {
        let (session, client) = try await Self.session(tick: .seconds(60))
        defer { client.shutDown() }
        try await client.setMotorMode(.enabled)
        session.lastStatus = try await client.daemonStatus()
        _ = try await client.gotoPose(MotorProbe.targets[0], duration: 1)
        #expect(await session.walkForCheck(to: .zeroPose, duration: 1) == .refused(.robotBusy))
        #expect(session.moveActivity == nil)
    }

    @Test("a walk holds the surfaces that drive, and a disconnect ends it")
    func disconnectDuringWalk() async throws {
        let (session, client) = try await Self.session(tick: .seconds(60))
        defer { client.shutDown() }
        try await client.setMotorMode(.enabled)
        session.lastStatus = try await client.daemonStatus()
        let walk = Task { await session.walkForCheck(to: MotorProbe.targets[0], duration: 1) }
        while session.teleopMayDrive { await Task.yield() }
        #expect(session.teleopHold == .recentring)
        session.disconnect()
        #expect(await walk.value == .failed(.connectionLost))
        #expect(await session.wakeForCheck() == .refused(.connectionLost))
    }

    @Test("a pose goes to the daemon with each axis and the antennas as right, left")
    func lanPose() async throws {
        let urlSession = StubURLProtocol.makeSession([
            "/api/move/goto": .init(statusCode: 200, json: #"{"uuid": "move-1"}"#),
            "/api/move/running": .init(statusCode: 200, json: #"[{"uuid": "move-1"}]"#),
        ])
        let connection = try RobotConnection(address: .init(host: "127.0.0.1"), session: urlSession)
        #expect(try await connection.gotoPose(MotorProbe.targets[0], duration: 1) == "move-1")
        let body = try #require(StubURLProtocol.bodies(for: urlSession).first)
        let sent = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(sent["antennas"] as? [Double] == [-0.6, 0.6])
        #expect(sent["body_yaw"] as? Double == 0.25)
        #expect((sent["head_pose"] as? [String: Double])?["z"] == -0.01)
    }

    /// The daemon runs `np.array(cmd.head).reshape(4, 4)`, so a head of any other length
    /// raises there and no answer comes back.
    @Test("a relayed pose, the neutral one too, carries the head as a 4×4 matrix")
    func relayPose() async throws {
        let channel = FakeDataChannel(replies: [
            "goto_target": #"{"status":"ok","command":"goto_target","completed":true}"#,
        ])
        let connection = RemoteRobotConnection(channel: channel, timeout: .seconds(2))
        _ = try await connection.gotoNeutral(duration: 1)
        _ = try await connection.gotoPose(MotorProbe.targets[1], duration: 1)
        let sent = channel.sent.compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }.filter { $0["type"] as? String == "goto_target" }
        try #require(sent.count == 2)
        #expect(sent[0]["head"] as? [Double] == [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
        #expect(sent[0]["antennas"] as? [Double] == [-0.1745, 0.1745])
        #expect((sent[1]["head"] as? [Double])?.count == 16)
        #expect(sent[1]["body_yaw"] as? Double == -0.25)
        #expect(sent[1]["duration"] as? Double == 1)
    }
}

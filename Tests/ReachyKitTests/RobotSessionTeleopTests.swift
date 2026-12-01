import Foundation
@testable import ReachyKit
import ReachyTestSupport
import simd
import Testing

/// Where a teleop surface starts from, and when it must not drive at all.
@MainActor
@Suite("RobotSession and teleop", .timeLimit(.minutes(1)))
struct RobotSessionTeleopTests {
    /// A real answer carries microseconds in `timestamp`, which the generated client's
    /// date transcoder refuses — the reason `stateFrame()` is not `fullState()`.
    private static let lanState = #"""
    {"control_mode":"enabled",
    "head_pose":{"x":0.002,"y":-0.001,"z":0.012,"roll":0.05,"pitch":-0.2,"yaw":0.7},
    "body_yaw":0.4,"antennas_position":[-0.3,0.25],"timestamp":"2026-11-30T09:12:03.418265Z"}
    """#

    @Test("the LAN reads one full state into the pose that holds it")
    func readsTheLANPose() async throws {
        let stub = StubURLProtocol.makeSession(["/api/state/full": .init(statusCode: 200, json: Self.lanState)])
        let connection = try RobotConnection(address: RobotAddress(host: "10.0.0.9"), session: stub)

        let pose = try #require(await RobotSession.preview(client: connection).currentPose())

        // World yaw as reported: the head is measured from the base, so nothing is added.
        #expect(pose == TeleopTarget(
            x: 0.002, y: -0.001, z: 0.012, roll: 0.05, pitch: -0.2, yaw: 0.7,
            bodyYaw: 0.4, antennaLeft: 0.25, antennaRight: -0.3
        ))
        #expect(StubURLProtocol.requests(for: stub).map { $0.url?.path } == ["/api/state/full"])
    }

    @Test("a refused read starts the surface at neutral rather than failing it")
    func aRefusedReadIsNoPose() async throws {
        let stub = StubURLProtocol.makeSession(["/api/state/full": .init(statusCode: 503)])
        let connection = try RobotConnection(address: RobotAddress(host: "10.0.0.9"), session: stub)

        #expect(await RobotSession.preview(client: connection).currentPose() == nil)
    }

    /// The relay sends the head as a nested 4×4; this is the decomposition the daemon's
    /// own `from_euler("xyz", …)` composes, run backwards.
    @Test("the relay's matrix comes back as the angles that built it")
    func readsTheRelayPose() async throws {
        let matrix = RigidTransform.transform(translation: SIMD3(0.001, 0, 0.01), rpy: SIMD3(0.1, -0.15, 0.6))
        let flat = RigidTransform.rowMajorValues(matrix)
        let rows = stride(from: 0, to: 16, by: 4).map { Array(flat[$0 ..< $0 + 4]) }
        let reply = try JSONSerialization.data(withJSONObject: ["state": [
            "head_pose": rows, "body_yaw": 0.25, "antennas": [-0.2, 0.15], "motor_mode": "enabled",
        ]])
        let channel = try FakeDataChannel(replies: ["get_state": #require(String(bytes: reply, encoding: .utf8))])
        let connection = RemoteRobotConnection(channel: channel, timeout: .seconds(5))

        let pose = try #require(await RobotSession.preview(client: connection).currentPose())

        #expect(abs(pose.yaw - 0.6) < 1e-9)
        #expect(abs(pose.pitch + 0.15) < 1e-9)
        #expect(abs(pose.roll - 0.1) < 1e-9)
        #expect(abs(pose.x - 0.001) < 1e-12)
        #expect(abs(pose.z - 0.01) < 1e-12)
        #expect(pose.bodyYaw == 0.25)
        #expect(pose.antennaRight == -0.2)
        #expect(pose.antennaLeft == 0.15)
    }

    @Test("a client that cannot read the pose is asked nothing")
    func aClientWithoutPoseReadsNothing() async {
        #expect(await RobotSession.preview().currentPose() == nil)
    }

    @Test("a reading without a head pose is no pose")
    func aFrameWithoutAHeadIsNoPose() {
        #expect(TeleopTarget(pose: RobotStateFrame(bodyYaw: 0.4, antennas: [0, 0])) == nil)
    }

    /// The truth table behind `\.teleopMayDrive`: a move in any phase or a power change of
    /// any kind holds the surfaces back, and a power change names itself first.
    @Test("teleop drives only with no move and no power change", arguments: [
        TeleopGateCase(move: nil, power: nil, hold: nil),
        TeleopGateCase(move: .playing(.preview(move: "dance")), power: nil, hold: .move),
        TeleopGateCase(move: .stopping(.preview(move: "dance")), power: nil, hold: .move),
        TeleopGateCase(move: .recentring(uuid: nil), power: nil, hold: .recentring),
        TeleopGateCase(move: .recentring(uuid: "parking"), power: nil, hold: .recentring),
        TeleopGateCase(move: nil, power: .wakingUp, hold: .powerTransition(.wakingUp)),
        TeleopGateCase(move: nil, power: .goingToSleep, hold: .powerTransition(.goingToSleep)),
        TeleopGateCase(
            move: .playing(.preview(move: "dance")),
            power: .stoppingBackend,
            hold: .powerTransition(.stoppingBackend)
        ),
    ])
    func gate(_ gate: TeleopGateCase) {
        let session = RobotSession.preview(powerTransition: gate.power, moveActivity: gate.move)

        #expect(session.teleopHold == gate.hold)
        #expect(session.teleopMayDrive == (gate.hold == nil))
    }

    /// Without the release, the parking after the stop puts a robot this session woke for
    /// the app to sleep (`RobotSessionStopParkingTests.aStopPutsAWokenRobotToSleepAtOnce`),
    /// under the pad the reader asked to drive. A negative, so the window is sampled.
    @Test("taking the robot from an app it was woken for leaves it awake")
    func takingTheRobotKeepsItAwake() async throws {
        let client = AppLifecycleClient(motorMode: .disabled, stoppingReads: 2, daemonVersion: "1.14.0")
        let session = await AppLifecycle.connected(client)
        _ = try await session.startApp(named: AppLifecycle.installedApp)
        let woken = client.recordedSteps

        let cleared = try await session.takeRobotFromApp()
        for _ in 0 ..< 20 {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(cleared)
        #expect(session.runningApp == nil)
        #expect(session.isAwake)
        #expect(client.recordedSteps == woken + [.stopApp])
        session.disconnect()
    }

    @Test("A takeover checks which app the daemon currently runs")
    func replacementKeepsControl() async throws {
        let client = AppLifecycleClient(daemonVersion: "1.14.0")
        let session = await AppLifecycle.connected(client)
        _ = try await session.startApp(named: AppLifecycle.installedApp)
        client.setRunning(.init(app: .preview(name: "replacement"), state: .running))

        #expect(try await !session.takeRobotFromApp(named: AppLifecycle.installedApp))
        #expect(!client.recordedSteps.contains(.stopApp))
        session.disconnect()
    }

    @Test("A refused takeover preserves the obligation to put the robot to sleep")
    func refusedTakeoverKeepsWakeOwner() async throws {
        let client = AppLifecycleClient(motorMode: .disabled, refuseStop: true, daemonVersion: "1.14.0")
        let session = await AppLifecycle.connected(client)
        _ = try await session.startApp(named: AppLifecycle.installedApp)
        await #expect(throws: ReachyKitError.appsUnavailable) { try await session.takeRobotFromApp() }
        try await session.stopCurrentApp()
        await AppLifecycle.waitUntil(client.recordedSteps.contains(.gotoSleep))
        #expect(client.recordedSteps.contains(.gotoSleep))
        session.disconnect()
    }
}

/// One row of the gate's truth table: what the robot is doing, and what holds teleop back.
struct TeleopGateCase: Sendable {
    let move: RobotSession.MoveActivity?
    let power: RobotSession.PowerTransition?
    let hold: RobotSession.TeleopHold?
}

import Foundation
@testable import ReachyKit
import ReachyMedia
import ReachySimulator
@testable import ReachyUI
import Testing

/// The check from its first tap to its report, over the in-process simulator. That robot
/// has no physics and no motor that can fail, so a fault here is put into the status by
/// the test.
@MainActor
@Suite("Robot check model", .serialized)
struct RobotCheckModelTests {
    @MainActor
    private final class Robot {
        let client: SimulatedRobotClient
        let session: RobotSession
        let reader: FirstRunStateReader

        /// The simulator moves by one tick for each time it wakes. A tick of 1 ms wakes late on a
        /// busy machine, and a walk then takes several times its duration.
        init(tick: Duration = .milliseconds(20), awake: Bool = true) async throws {
            var configuration = RobotSession.Configuration()
            configuration.movePollInterval = .milliseconds(5)
            configuration.pollInterval = .milliseconds(20)
            session = RobotSession(configuration: configuration)
            let defaults = try #require(UserDefaults(suiteName: "RobotCheckModel"))
            session.knownRobots = KnownRobotStore(defaults: defaults)
            client = try #require(SimulatedRobotClient(name: "Kitchen", tick: tick))
            if awake {
                try await client.setMotorMode(.enabled)
            }
            #expect(await session.connect(simulating: client))
            reader = FirstRunStateReader(stream: client)
        }

        func model(readPose: RobotCheckModel.ReadPose? = nil) -> RobotCheckModel {
            let reader = reader
            return RobotCheckModel(
                session: session,
                readPose: readPose ?? { try await reader.next(within: .seconds(30)) },
                settleTime: .milliseconds(50),
                pollInterval: .milliseconds(5)
            )
        }

        deinit { client.shutDown() }
    }

    private static func finish(_ model: RobotCheckModel) async {
        var last: Task<Void, Never>?
        while let motion = model.motion, motion != last {
            await motion.value
            last = motion
        }
    }

    @Test("a robot that follows each command passes, and stands where it stood")
    func pass() async throws {
        let robot = try await Robot()
        let start = try #require(await robot.session.currentPose())
        let model = robot.model()
        model.begin()
        model.move()
        await Self.finish(model)
        #expect(model.plan.asksAboutMovement)
        #expect(model.plan.evidence.allSatisfy { $0.verdict == .pass }, "\(model.plan.evidence)")
        model.sawMovement(true)
        #expect(model.plan.result(.motors) == .init(.pass, .movedAsCommanded))
        let end = try #require(await robot.session.currentPose())
        #expect(abs(end.bodyYaw - start.bodyYaw) < 0.02)
        #expect(abs(end.antennaLeft - start.antennaLeft) < 0.02)

        // The simulator has no camera, no voice and no speaker, and the report says so.
        for _ in 0 ..< 3 { model.skip() }
        let report = try #require(model.report?.text)
        for line in [
            "- motors: pass", "- camera: not-checked (no-camera)", "- sound: not-checked (no-speaker)",
            "- robot after the check: restored", "- Robot: mockup", "- Connection: simulator",
        ] {
            #expect(report.contains(line), "\(line)")
        }
    }

    @Test("one motor that reads the same angle all the time is the one named")
    func stuckMotor() async throws {
        let robot = try await Robot()
        let reader = robot.reader
        let model = robot.model {
            let frame = try await reader.next(within: .seconds(30))
            var joints = frame?.headJoints ?? []
            if joints.count == 7 { joints[RobotMotor.neck2.rawValue] = -0.62 }
            return RobotStateFrame(headJoints: joints, antennas: frame?.antennas)
        }
        model.begin()
        model.move()
        await Self.finish(model)
        #expect(model.plan.evidence.filter { $0.verdict == .problem }.map(\.motor) == [.neck2])
        #expect(model.plan.result(.motors) == .init(.problem, .missedPosition))
    }

    @Test("a robot that reports no joints is not checked, whatever the owner saw")
    func unmeasured() async throws {
        let robot = try await Robot()
        let model = robot.model { RobotStateFrame(headJoints: nil, antennas: nil) }
        model.begin()
        model.move()
        await Self.finish(model)
        model.sawMovement(true)
        #expect(model.plan.result(.motors) == .init(.notChecked, .noMeasurement))
    }

    @Test("a cancel in the middle brings a sleeping robot back to sleep, and closes")
    func cancel() async throws {
        let robot = try await Robot(awake: false)
        let model = robot.model()
        model.begin()
        #expect(!model.canMove, "nothing read the motors yet")
        model.adopt(sleepPose: .checked(.unavailable))
        model.move()
        while model.plan.motion != .probe(0) { await Task.yield() }
        model.cancel()
        #expect(model.plan.screen == .restoring)
        #expect(!model.mayDismiss)
        await Self.finish(model)
        #expect(model.plan.screen == .closed)
        #expect(model.plan.readings.count <= 1)
        #expect(!robot.session.isAwake)
    }

    @Test("a limp robot with a motor out of place is not woken")
    func outOfPlace() async throws {
        let robot = try await Robot(awake: false)
        let model = robot.model()
        model.begin()
        model.adopt(sleepPose: .checked(.outOfPosition(misplaced: [.neck1], swaps: [])))
        #expect(!model.canMove)
        model.move()
        #expect(model.motion == nil)
        #expect(!robot.session.isAwake)
    }

    /// The way back belongs to the robot that the check moved.
    @Test("another connection gets no motion from an old check")
    func otherConnection() async throws {
        let robot = try await Robot(tick: .seconds(60))
        let model = robot.model()
        model.begin()
        model.move()
        while robot.session.teleopMayDrive { await Task.yield() }
        robot.session.disconnect()
        let second = try #require(SimulatedRobotClient(name: "Second"))
        defer { second.shutDown() }
        try await second.setMotorMode(.enabled)
        #expect(await robot.session.connect(simulating: second))
        await Self.finish(model)
        #expect(try await second.runningMoveUUIDs().isEmpty)
        #expect(try await second.teleopPose() == TeleopTarget())
        #expect(model.obstacle(for: .motors) == .connectionLost)
        model.noteFaults(MotorFaults(motorsOff: ["left_antenna"]))
        #expect(model.plan.faults == nil)
        model.cancel()
        #expect(model.plan.screen == .report)
        #expect(model.plan.restoration == .notRestored(.connectionLost))
    }

    @Test("a fault that the daemon reports is the result, and the report carries it")
    func fault() throws {
        let session = RobotSession.preview(status: .preview(
            motorFaults: MotorFaults(motorsOff: ["left_antenna"], hardwareErrors: ["left_antenna": ["Overload Error"]])
        ))
        let model = RobotCheckModel(session: session, readPose: nil)
        model.begin()
        model.noteFaults(session.reportedMotorFaults)
        for _ in 0 ..< 4 { model.skip() }
        #expect(model.plan.result(.motors) == .init(.problem, .robotReportsFault))
        let report = try #require(model.report?.text)
        #expect(report.contains("- Motors off: left_antenna"))
        #expect(report.contains("- left_antenna reports: Overload Error"))
    }

    @Test("the report holds neither the robot nor the account")
    func privateValues() throws {
        let session = RobotSession.preview(status: .preview(error: "Kitchen at 10.0.0.7 failed for ada-l"))
        let defaults = try #require(UserDefaults(suiteName: "RobotCheckModel.names"))
        session.knownRobots = KnownRobotStore(defaults: defaults)
        session.knownRobots.remember(
            identity: .init(hardwareID: "serial-77", name: "Kitchen", daemonVersion: nil),
            address: .init(host: "10.0.0.7")
        )
        let model = RobotCheckModel(session: session, readPose: nil, context: .init(accountName: "ada-l"))
        model.begin()
        for _ in 0 ..< 4 { model.skip() }
        let report = try #require(model.report?.text)
        for value in ["Kitchen", "10.0.0.7", "serial-77", "ada-l"] {
            #expect(!report.contains(value), "\(value)")
        }
        #expect(report.contains("failed for"))
    }

    @Test("no picture is a problem only when the camera could have shown one")
    func noPicture() {
        func result(_ status: Components.Schemas.DaemonStatus) -> RobotCheckPlan.Result {
            let model = RobotCheckModel(session: .preview(status: status), readPose: nil)
            model.begin()
            model.skip()
            model.sawPicture(false)
            return model.plan.result(.camera)
        }
        #expect(result(.preview()) == .init(.problem, .ownerSawNoPicture))
        #expect(result(.preview(mediaReleased: true)) == .init(.notChecked, .mediaInUse))
        #expect(result(.preview(motorMode: .disabled)) == .init(.notChecked, .asleep))
    }

    @Test("each reason and each verdict has words")
    func captions() {
        for reason in RobotCheckPlan.Reason.allCases {
            #expect(!String(localized: RobotCheckCaption.text(for: reason)).isEmpty)
        }
        #expect(String(localized: MotorModeCaption.text(for: .enabled, faults: MotorFaults(motorsOff: ["a"])))
            != String(localized: MotorModeCaption.text(for: .enabled)))
    }
}

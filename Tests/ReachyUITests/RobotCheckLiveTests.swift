import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// The robot check against a real daemon with MuJoCo behind it. Skipped unless
/// `REACHY_SIM_HOST` is set, as `SimulatorIntegrationTests` is; `REACHY_SIM_PORT` names a
/// daemon on another port.
///
/// It holds the LAN route of an awake robot: both poses, the joints off the state socket and
/// the way back. MuJoCo answers `enabled` whatever it is asked, so the wake and the sleep are
/// `RobotCheckModelTests`' alone. **It has no motor fault and no sag of a worn joint**, so it
/// says nothing about the tolerance on a robot.
@MainActor
@Suite(
    "Live robot check",
    .serialized,
    .enabled(if: ProcessInfo.processInfo.environment["REACHY_SIM_HOST"] != nil)
)
struct RobotCheckLiveTests {
    @Test("a robot follows both poses and goes back to where it stood", .timeLimit(.minutes(2)))
    func wholeMotorStep() async throws {
        let environment = ProcessInfo.processInfo.environment
        let address = RobotAddress(
            host: environment["REACHY_SIM_HOST"] ?? "127.0.0.1",
            port: environment["REACHY_SIM_PORT"].flatMap(Int.init) ?? 8000
        )
        let session = RobotSession()
        session.knownRobots = try KnownRobotStore(defaults: #require(UserDefaults(suiteName: "RobotCheckLive")))
        try #require(await session.connect(to: address))
        defer { session.disconnect() }
        let start = TeleopTarget(yaw: 0.1, antennaLeft: 0.4, antennaRight: -0.2)
        #expect(await session.walkForCheck(to: start, duration: 1) == .done(reading: nil))

        let model = RobotCheckModel(
            session: session, readPose: RobotSenses.source(for: session, connection: nil)?.readPose
        )
        model.begin()
        model.move()
        var last: Task<Void, Never>?
        while let motion = model.motion, motion != last {
            await motion.value
            last = motion
        }
        #expect(model.plan.asksAboutMovement)
        #expect(model.plan.evidence.allSatisfy { $0.verdict == .pass }, "\(model.plan.evidence)")
        model.sawMovement(true)
        model.cancel()
        #expect(model.plan.screen == .closed)
        #expect(model.plan.restoration == .restored)
        let end = try #require(await session.currentPose())
        #expect(abs(end.yaw - start.yaw) < 0.05)
        #expect(abs(end.bodyYaw) < 0.05)
        #expect(abs(end.antennaLeft - start.antennaLeft) < 0.05)
        #expect(abs(end.antennaRight - start.antennaRight) < 0.05)
    }
}

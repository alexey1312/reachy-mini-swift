import Foundation
@testable import ReachyKit
import Testing

/// A robot on the LAN that is away for some attempts after its update, then answers.
private final class RestartingRobot: RobotAPIClient, @unchecked Sendable {
    private let lock = NSLock()
    private var refusals: Int
    private var dials = 0
    private let version: String
    private let state: Components.Schemas.DaemonState

    init(refusals: Int, version: String = "1.16.0", state: Components.Schemas.DaemonState = .running) {
        self.refusals = refusals
        self.version = version
        self.state = state
    }

    var dialCount: Int {
        lock.withLock { dials }
    }

    func handshake() async throws -> RobotConnection.Handshake {
        let refuses = lock.withLock {
            dials += 1
            refusals -= 1
            return refusals >= 0
        }
        guard !refuses else { throw URLError(.cannotConnectToHost) }
        return .init(
            identity: RobotIdentity(hardwareID: "hw-lan", name: "kitchen", daemonVersion: version),
            status: .preview(state: state, wirelessVersion: true, version: version),
            supportsRename: false
        )
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        .preview(state: state, wirelessVersion: true, version: version)
    }

    func wakeUp() async throws -> String {
        ""
    }

    func gotoSleep() async throws -> String {
        ""
    }
}

@MainActor
@Suite("The return of a robot after its update", .timeLimit(.minutes(1)))
struct RobotSessionUpdateReturnTests {
    private let address = RobotAddress(host: "10.0.0.9")

    /// A session whose robot went down to finish the update: the link is still there, and
    /// the last status is the old daemon's.
    private func session(_ robot: RestartingRobot, previous: String = "1.15.1") -> RobotSession {
        let session = RobotSession { _ in robot }
        session.link = .lan(address)
        session.lastStatus = .preview(state: .running, wirelessVersion: true, version: previous)
        return session
    }

    private func waitUntil(_ description: String, _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(20)
        while ContinuousClock.now < deadline {
            if condition() {
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("timed out waiting until \(description)")
    }

    /// Daemon 1.16.0 reinstalls the conversation app before its API answers, and two
    /// minutes did not cover that.
    @Test("the wait is long enough for the first start of a new daemon")
    func budget() {
        #expect(RobotSession.updateRestartBudget == .seconds(600))
    }

    @Test("a robot that refuses the first attempts is waited for")
    func waitsOutTheRefusals() async {
        let robot = RestartingRobot(refusals: 5)
        let session = session(robot)

        let version = await session.reconnectAfterUpdate(timeout: .seconds(30), pollInterval: .milliseconds(5))

        #expect(version == "1.16.0")
        #expect(robot.dialCount == 6)
        session.disconnect()
    }

    /// Before, the loop dialled again after one poll, and a manual dial also brings
    /// automatic reconnect back.
    @Test("Cancel ends the wait, and the robot is not dialled again")
    func cancelEndsTheWait() async {
        let robot = RestartingRobot(refusals: .max)
        let session = session(robot)
        let wait = Task {
            await session.reconnectAfterUpdate(timeout: .seconds(30), pollInterval: .milliseconds(50))
        }
        await waitUntil("an attempt failed") { session.robotError != nil }

        session.disconnect()
        let dials = robot.dialCount

        #expect(await wait.value == nil)
        #expect(robot.dialCount == dials)
        #expect(session.phase == .idle)
        #expect(!session.automaticConnectionAllowed)
        #expect(!session.isReconnectingAfterUpdate)
    }

    @Test("another robot chosen meanwhile keeps the session")
    func anotherRobotKeepsTheSession() async {
        let updating = RestartingRobot(refusals: .max)
        let other = RestartingRobot(refusals: 0, version: "1.14.0")
        let elsewhere = RobotAddress(host: "10.0.0.20")
        let session = RobotSession { $0 == elsewhere ? other : updating }
        session.link = .lan(address)
        let wait = Task {
            await session.reconnectAfterUpdate(timeout: .seconds(30), pollInterval: .milliseconds(50))
        }
        await waitUntil("an attempt failed") { session.robotError != nil }

        session.disconnect()
        #expect(await session.connect(to: elsewhere))

        #expect(await wait.value == nil)
        #expect(session.address == elsewhere)
        session.disconnect()
    }

    /// The gate has a button for a backend that is down, and one more attempt would take
    /// it away again.
    @Test("a new daemon whose motors did not start ends the wait on its gate")
    func backendDownOnTheNewVersion() async {
        let session = session(RestartingRobot(refusals: 1, state: .error))

        let version = await session.reconnectAfterUpdate(timeout: .seconds(30), pollInterval: .milliseconds(5))

        #expect(version == "1.16.0")
        guard case .connecting(.backendUnavailable) = session.phase else {
            Issue.record("expected the backend gate, got \(session.phase)")
            return
        }
        session.disconnect()
    }

    @Test("the old daemon on its way out does not end the wait")
    func backendDownOnTheOldVersion() async {
        let robot = RestartingRobot(refusals: 0, version: "1.15.1", state: .stopped)
        let session = session(robot)

        let wait = Task {
            await session.reconnectAfterUpdate(timeout: .seconds(30), pollInterval: .milliseconds(5))
        }
        await waitUntil("the robot was dialled again") { robot.dialCount > 2 }

        session.disconnect()
        #expect(await wait.value == nil)
    }
}

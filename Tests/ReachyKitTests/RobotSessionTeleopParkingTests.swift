import Foundation
@testable import ReachyKit
import Testing

/// Leaving the last teleop surface parks the robot, and only when somebody drove it
/// and nothing else owns it.
@MainActor
@Suite("RobotSession parks after teleop", .timeLimit(.minutes(1)))
struct RobotSessionTeleopParkingTests {
    private static let daemon = "1.14.0"

    @Test("the last surface that drove parks the robot")
    func parksADrivenRobot() async {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client)

        let visit = session.beginTeleop()
        let parking = await session.endTeleop(visit, drove: true)

        #expect(parking == .parked)
        #expect(client.neutralCalls == 1)
        // Followed as a move, and over when the daemon drops the task.
        await AppLifecycle.waitUntil(session.moveActivity == nil)
        #expect(session.moveActivity == nil)
        session.disconnect()
    }

    @Test("a surface that only looked parks nothing")
    func skipsAnUndrivenRobot() async {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client)

        let parking = await session.endTeleop(session.beginTeleop(), drove: false)

        #expect(parking == .skipped(.notDriven))
        #expect(client.neutralCalls == 0)
        session.disconnect()
    }

    /// The transition parks the robot itself, and a `goto` sent into it is two motions
    /// on one robot.
    @Test("a power transition in flight parks nothing")
    func skipsDuringAPowerTransition() async {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client)
        let visit = session.beginTeleop()

        session.powerTransition = .goingToSleep
        let parking = await session.endTeleop(visit, drove: true)
        session.powerTransition = nil

        #expect(parking == .skipped(.powerTransition))
        #expect(client.neutralCalls == 0)
        session.disconnect()
    }

    /// The app owns the head, and the daemon's idle reset parks it when the app lets go.
    @Test("an app holding the robot parks nothing")
    func skipsWhileAnAppRuns() async throws {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client)
        _ = try await session.startApp(named: AppLifecycle.installedApp)

        let parking = await session.endTeleop(session.beginTeleop(), drove: true)

        #expect(parking == .skipped(.appRunning))
        #expect(client.neutralCalls == 0)
        session.disconnect()
    }

    @Test("an asleep robot parks nothing")
    func skipsAnAsleepRobot() async {
        let client = AppLifecycleClient(motorMode: .disabled, daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client)

        let parking = await session.endTeleop(session.beginTeleop(), drove: true)

        #expect(parking == .skipped(.asleep))
        #expect(client.neutralCalls == 0)
        session.disconnect()
    }

    /// The move's own end parks the robot; a parking now would claim the slot over it.
    @Test("a move holding the slot parks nothing")
    func skipsWhileAMoveRuns() async {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client)
        let visit = session.beginTeleop()

        session.moveActivity = .playing(.preview(move: "dance"))
        let parking = await session.endTeleop(visit, drove: true)

        #expect(parking == .skipped(.moveRunning))
        #expect(client.neutralCalls == 0)
        #expect(session.moveActivity == .playing(.preview(move: "dance")))
        session.moveActivity = nil
        session.disconnect()
    }

    /// The Controller screen pushed over the camera's pad: the pad drove, the screen did
    /// not, and the head is still off neutral when the screen closes.
    @Test("a hand-over parks once, when the last surface leaves, for what the first one did")
    func handOverParksOnce() async {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client)
        let pad = session.beginTeleop()
        let screen = session.beginTeleop()

        #expect(await session.endTeleop(pad, drove: true) == nil)
        #expect(client.neutralCalls == 0)
        #expect(await session.endTeleop(screen, drove: false) == .parked)
        #expect(client.neutralCalls == 1)
        // A visit handed back twice is not a second surface leaving.
        #expect(await session.endTeleop(screen, drove: true) == nil)
        session.disconnect()
    }

    /// SwiftUI does not promise which of two surfaces it reports first, so a surface that
    /// begins inside the grace takes the visit over. **The duration is not the assertion**
    /// here: the grace is long enough that the poll below always lands inside it.
    @Test("a surface that begins within the grace takes over from the one that left")
    func graceLetsTheNextSurfaceTakeOver() async {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client, teleopHandOverGrace: .seconds(2))
        let pad = session.beginTeleop()

        let ending = Task { await session.endTeleop(pad, drove: true) }
        await AppLifecycle.waitUntil(session.teleopVisits.open.isEmpty)
        let screen = session.beginTeleop()

        #expect(await ending.value == nil)
        #expect(client.neutralCalls == 0)
        #expect(await session.endTeleop(screen, drove: false) == .parked)
        #expect(client.neutralCalls == 1)
        session.disconnect()
    }

    @Test("A new connection cancels parking from the previous connection")
    func reconnectDuringGrace() async {
        let first = AppLifecycleClient(daemonVersion: Self.daemon)
        let second = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(first, teleopHandOverGrace: .seconds(1))
        let visit = session.beginTeleop()
        let ending = Task { await session.endTeleop(visit, drove: true) }
        await AppLifecycle.waitUntil(session.teleopVisits.open.isEmpty)
        await session.connect(using: second)

        #expect(await ending.value == nil)
        #expect(second.neutralCalls == 0)
        session.disconnect()
    }

    @Test("Only the last visit can park after two visits close during the grace period")
    func shortVisitRestartsGrace() async {
        let client = AppLifecycleClient(daemonVersion: Self.daemon)
        let session = await AppLifecycle.connected(client, teleopHandOverGrace: .seconds(1))
        let first = session.beginTeleop()
        let earlier = Task { await session.endTeleop(first, drove: true) }
        await AppLifecycle.waitUntil(session.teleopVisits.open.isEmpty)
        let second = session.beginTeleop()
        let later = Task { await session.endTeleop(second, drove: false) }

        #expect(await earlier.value == nil)
        #expect(await later.value == .parked)
        #expect(client.neutralCalls == 1)
        session.disconnect()
    }
}

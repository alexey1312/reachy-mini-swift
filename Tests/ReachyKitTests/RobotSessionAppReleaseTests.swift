import Foundation
@testable import ReachyKit
import Testing

/// The stop a screen asks for when something else is about to drive the robot —
/// a hosted web app (ADR 0006) — and the wait that makes it safe.
///
/// The power ladder has the same stop and the same wait in `releaseRunningApp()`,
/// and files a refusal on `robotError`. This one throws it, because the screen
/// that asked owns the failure.
@MainActor
@Suite("RobotSession stop and wait", .timeLimit(.minutes(1)))
struct RobotSessionAppReleaseTests {
    private func connected(
        _ client: AppLifecycleClient,
        appStopTimeout: Duration = .seconds(10)
    ) async -> RobotSession {
        let session = await AppLifecycle.connected(client, appStopTimeout: appStopTimeout)
        try? await session.refreshCurrentApp()
        return session
    }

    /// The daemon goes on naming the app for three readings after the 200, which
    /// is what the real route does. Answering on the 200 would let the caller's
    /// motion run over the daemon's own return to zero.
    @Test("a running app is stopped, and the answer waits for the daemon to let go")
    func stopsAndWaits() async throws {
        let client = AppLifecycleClient(running: .preview(.running), stoppingReads: 3)
        let session = await connected(client)

        let released = try await session.stopRunningAppAndWait()

        #expect(released)
        #expect(session.runningApp?.isBusy != true)
        #expect(client.recordedSteps.first == .stopApp)
        #expect(client.neutralCalls == 1)
        #expect(!session.isRecentring)
        session.disconnect()
    }

    @Test("with no app holding the robot nothing is sent, and the slot reads clear")
    func nothingToStop() async throws {
        let client = AppLifecycleClient()
        let session = await connected(client)

        let released = try await session.stopRunningAppAndWait()

        #expect(released)
        #expect(client.recordedSteps.isEmpty)
        session.disconnect()
    }

    /// The daemon refuses a second stop with 400 while the first one runs, so an
    /// app that is already stopping is only waited for.
    @Test("an app that is already stopping is waited for, not stopped again")
    func stoppingIsWaitedFor() async throws {
        let client = AppLifecycleClient(running: .preview(.stopping))
        let session = await connected(client)
        #expect(session.runningApp?.state == .stopping)

        let wait = Task { try await session.stopRunningAppAndWait() }
        client.setRunning(nil)
        let released = try await wait.value

        #expect(released)
        #expect(!client.recordedSteps.contains(.stopApp))
        session.disconnect()
    }

    /// `stopping` is a one-way door no client can open, so the wait is bounded.
    /// The caller then knows the app still holds the robot and does not drive it.
    @Test("an app that never lets go answers false at the deadline")
    func wedgedAppAnswersFalse() async throws {
        let client = AppLifecycleClient(running: .preview(.stopping))
        let session = await connected(client, appStopTimeout: .milliseconds(300))

        let released = try await session.stopRunningAppAndWait()

        #expect(!released)
        #expect(session.runningApp?.isBusy == true)
        session.disconnect()
    }

    @Test("the handover reads an app that started after the last poll")
    func detectsNewApp() async throws {
        let client = AppLifecycleClient()
        let session = await connected(client)
        defer { session.disconnect() }
        let started = RobotAppStatus.preview(.running)
        client.setRunning(started)

        #expect(session.runningApp == nil)
        #expect(try await session.appForHandover() == started)
        #expect(client.recordedSteps.isEmpty)
    }

    @Test("confirmation for the previous app cannot stop its replacement")
    func keepsReplacementRunning() async {
        let first = RobotAppStatus.preview(.running)
        let client = AppLifecycleClient(running: first)
        let session = await connected(client)
        defer { session.disconnect() }
        let replacement = RobotAppStatus(app: .preview(name: "replacement"), state: .running)
        client.setRunning(replacement)

        await #expect(throws: ReachyKitError.daemonBusy) {
            _ = try await session.stopRunningAppAndWait(stopping: first.app.name)
        }
        #expect(!client.recordedSteps.contains(.stopApp))
        #expect(session.runningApp?.app.name == replacement.app.name)
    }

    @Test("the handover waits for the last motor command after a stop")
    func waitsForMotors() async throws {
        let client = AppLifecycleClient(motorMode: .disabled, sleepMoveReads: 3)
        let session = await connected(client)
        defer { session.disconnect() }
        _ = try await session.startApp(named: AppLifecycle.installedApp)

        #expect(try await session.stopRunningAppAndWait())
        #expect(client.recordedSteps.last == .motorMode(.disabled))
    }

    @Test("a disconnect during the stop wait aborts the handover")
    func disconnectAbortsWait() async {
        let client = AppLifecycleClient(running: .preview(.stopping))
        let session = await connected(client)
        let reads = client.appReadCount
        let wait = Task { try await session.stopRunningAppAndWait() }
        await AppLifecycle.waitUntil(client.appReadCount >= reads + 2)
        session.disconnect()

        await #expect(throws: ReachyKitError.notConnected) { try await wait.value }
        #expect(!client.recordedSteps.contains(.stopApp))
    }

    /// The refusal belongs to the screen that asked, and `robotError` holds the
    /// connection and power alone (`RobotSessionErrorOwnershipTests`).
    @Test("a refused stop is thrown to the caller and left off robotError")
    func refusalIsThrown() async {
        let client = AppLifecycleClient(running: .preview(.running), stopFailure: ReachyKitError.daemonBusy)
        let session = await connected(client)

        await #expect(throws: ReachyKitError.daemonBusy) {
            _ = try await session.stopRunningAppAndWait()
        }
        #expect(session.robotError == nil)
        #expect(session.runningApp?.isBusy == true)
        session.disconnect()
    }
}

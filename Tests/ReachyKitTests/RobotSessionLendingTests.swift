import Foundation
@testable import ReachyKit
import Testing

private final class LentClient: RobotAPIClient, @unchecked Sendable {
    static let identity = RobotIdentity(hardwareID: "hw-lent", name: "kitchen", daemonVersion: "1.16.0")
    private let failure: (any Error)?
    /// Runs inside every request, so a test sees the phase of an attempt under way.
    private let onRequest: @MainActor @Sendable () -> Void

    init(failure: (any Error)? = nil, onRequest: @escaping @MainActor @Sendable () -> Void = {}) {
        self.failure = failure
        self.onRequest = onRequest
    }

    func handshake() async throws -> RobotConnection.Handshake {
        try await RobotConnection.Handshake(identity: Self.identity, status: daemonStatus())
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        await onRequest()
        if let failure {
            throw failure
        }
        return .preview(state: .running, wirelessVersion: false)
    }

    func wakeUp() async throws -> String {
        ""
    }

    func gotoSleep() async throws -> String {
        ""
    }
}

/// The robot lent to a web app, and taken back (ADR 0006, decision 3).
@MainActor
@Suite("Lending the robot", .timeLimit(.minutes(1)))
struct RobotSessionLendingTests {
    private func session() -> RobotSession {
        let session = RobotSession { _ in
            Issue.record("a lent robot must not be dialled")
            throw ReachyKitError.notConnected
        }
        // The shared table is the developer's own, and it can hold thousands of robots.
        if let defaults = UserDefaults(suiteName: "RobotSessionLendingTests") {
            session.knownRobots = KnownRobotStore(defaults: defaults)
        }
        return session
    }

    private func lent() async -> RobotSession {
        let session = session()
        #expect(await session.connect(using: LentClient()))
        #expect(session.lend())
        return session
    }

    @Test("lending ends the connection and keeps the identity")
    func lendKeepsTheIdentity() async {
        let session = await lent()

        #expect(session.phase == .lent(LentClient.identity))
        #expect(session.isLent)
        #expect(session.connectedIdentity == LentClient.identity)
        #expect(session.client == nil)
        #expect(!session.isRemote)
        #expect(session.automaticConnectionAllowed)
    }

    /// Over the LAN a web app's session lives beside this one, and with no connection
    /// there is nothing to end.
    @Test("only a connected relay session is lent")
    func onlyARelaySessionIsLent() {
        let idle = session()
        #expect(!idle.lend())
        #expect(idle.phase == .idle)

        let onTheLAN = RobotSession.preview()
        #expect(!onTheLAN.lend())
        #expect(!onTheLAN.isLent)
    }

    @Test("no way in dials a lent robot")
    func nothingDials() async throws {
        let session = await lent()
        let address = try #require(RobotAddress(parsing: "192.168.1.20"))

        #expect(await !session.connect(to: address))
        #expect(await !session.connect(to: address, automatically: true))
        #expect(await !session.connect(using: LentClient()))

        #expect(session.phase == .lent(LentClient.identity))
    }

    /// The gate comes up for a connecting phase, so none may show on the way back.
    @Test("taking the robot back goes straight from lent to connected")
    func takeBackSkipsTheGate() async {
        let session = await lent()
        var seen: [RobotSession.ConnectionPhase] = []

        #expect(await session.takeBack(using: LentClient { seen.append(session.phase) }))

        #expect(session.phase == .connected(LentClient.identity))
        #expect(session.isRemote)
        #expect(!seen.isEmpty)
        #expect(seen.allSatisfy { $0 == .lent(LentClient.identity) || $0 == .connected(LentClient.identity) })
    }

    @Test("a robot that does not answer ends on the gate's failed step")
    func takeBackFailureShowsTheGate() async {
        let session = await lent()

        #expect(await !session.takeBack(using: LentClient(failure: ReachyKitError.daemonRejected(statusCode: 503))))

        guard case .connecting(.failed(.connect, _)) = session.phase else {
            Issue.record("expected a failed step, got \(session.phase)")
            return
        }
        #expect(!session.isLent)
    }

    @Test("a robot that central never listed ends on the gate, and can be dialled again")
    func failToTakeBackShowsTheGate() async {
        let session = await lent()

        session.failToTakeBack("Not listed")

        #expect(session.phase == .connecting(.failed(.connect, message: "Not listed")))
        #expect(await session.connect(using: LentClient()))
    }

    @Test("only a lent robot is taken back")
    func takeBackNeedsALoan() async {
        let session = session()

        #expect(await !session.takeBack(using: LentClient()))
        session.failToTakeBack("Not listed")

        #expect(session.phase == .idle)
    }
}

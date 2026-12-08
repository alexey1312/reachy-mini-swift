import Foundation
@testable import ReachyKit
import Testing

/// A relayed robot whose update the session drives: what central lists it as, which
/// version it reports before and after, and what the session asked of it.
private final class RelayUpdateStub: RobotAPIClient, RelayDaemonUpdateClient, @unchecked Sendable {
    private let lock = NSLock()
    private var versions: [String]
    private var starts: [Bool] = []
    private var returns: [String?] = []
    private var budgets: [Duration] = []
    private let comesBack: Bool
    /// The robot stays away until the wait for it is cancelled.
    private let staysAway: Bool
    let isWirelessRobot: Bool

    init(versions: [String], isWirelessRobot: Bool = true, comesBack: Bool = true, staysAway: Bool = false) {
        self.versions = versions
        self.isWirelessRobot = isWirelessRobot
        self.comesBack = comesBack
        self.staysAway = staysAway
    }

    var askedBudgets: [Duration] {
        lock.withLock { budgets }
    }

    var startedPreReleaseFlags: [Bool] {
        lock.withLock { starts }
    }

    var notedReturns: [String?] {
        lock.withLock { returns }
    }

    /// The first version until the robot comes back, then the next one.
    private var version: String {
        lock.withLock { versions[0] }
    }

    func handshake() async throws -> RobotConnection.Handshake {
        let version = version
        return .init(
            identity: RobotIdentity(hardwareID: "hw-relay", name: "kitchen", daemonVersion: version),
            status: .preview(state: .running, wirelessVersion: false, version: version),
            supportsRename: false
        )
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        .preview(state: .running, wirelessVersion: false, version: version)
    }

    func wakeUp() async throws -> String {
        ""
    }

    func gotoSleep() async throws -> String {
        ""
    }

    func startUpdate(preRelease: Bool) async throws -> String {
        lock.withLock { starts.append(preRelease) }
        return "relay-update-1"
    }

    func updateLog(jobID _: String) async -> AsyncStream<UpdateLogEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: UpdateLogEvent.self)
        continuation.yield(.line("Updating daemon venv..."))
        continuation.yield(.closed)
        continuation.finish()
        return stream
    }

    func awaitReturn(within budget: Duration) async -> Bool {
        lock.withLock { budgets.append(budget) }
        if staysAway {
            try? await Task.sleep(for: .seconds(30))
        }
        guard comesBack else { return false }
        lock.withLock {
            if versions.count > 1 {
                versions.removeFirst()
            }
        }
        return true
    }

    func noteReturn(version: String?) async {
        lock.withLock { returns.append(version) }
    }
}

@MainActor
@Suite("Robot update over the relay, in the session", .timeLimit(.minutes(1)))
struct RobotSessionRelayUpdateTests {
    private func session() -> RobotSession {
        RobotSession { _ in
            Issue.record("a relayed robot is never dialled by address")
            throw ReachyKitError.wirelessFeaturesUnavailable
        }
    }

    /// The relayed status says `wireless_version: false`, so the LAN's gate would hide the
    /// card. Central's listing is what says the robot is a Wireless.
    @Test("a Wireless over the relay can update itself, and a Lite cannot")
    func capabilityFollowsTheListing() async {
        let wireless = session()
        await wireless.connect(using: RelayUpdateStub(versions: ["1.14.0"]))
        let lite = session()
        await lite.connect(using: RelayUpdateStub(versions: ["1.14.0"], isWirelessRobot: false))

        #expect(!wireless.supportsWirelessFeatures)
        #expect(wireless.canUpdateOverRelay)
        #expect(wireless.canUpdateDaemon)
        #expect(!wireless.canConfigureWiFi)
        #expect(!lite.canUpdateOverRelay)
        #expect(!lite.canUpdateDaemon)
    }

    @Test(
        "the gate names the way out that the robot has",
        arguments: [
            ("1.8.4", true, true, false),
            ("1.8.2", true, true, false),
            ("1.8.1", true, false, true),
            ("1.8.1", false, false, false),
        ]
    )
    func gateRequirement(version: String, isWireless: Bool, canSelfUpdate: Bool, needsFlasher: Bool) async {
        let session = session()

        await session.connect(using: RelayUpdateStub(versions: [version], isWirelessRobot: isWireless))

        guard case let .connecting(.needsDaemonUpdate(_, requirement)) = session.phase else {
            Issue.record("expected the update gate, got \(session.phase)")
            return
        }
        #expect(requirement.reported == version)
        #expect(requirement.canSelfUpdate == canSelfUpdate)
        #expect(requirement.needsFlasher == needsFlasher)
    }

    /// The first version sends stable releases only, whatever the app-wide switch says.
    @Test("the relay closes the beta channel")
    func sendsStableOverTheRelay() async throws {
        let session = session()
        let stub = RelayUpdateStub(versions: ["1.14.0"])
        await session.connect(using: stub)

        #expect(!session.offersPreReleaseUpdates)
        _ = try await session.startUpdate(preRelease: true)

        #expect(stub.startedPreReleaseFlags == [false])
    }

    /// There is no address over the relay, and the log still arrives.
    @Test("the log comes from the relay, with no address")
    func logComesFromTheRelay() async throws {
        let session = session()
        await session.connect(using: RelayUpdateStub(versions: ["1.14.0"]))
        #expect(session.address == nil)

        var events: [UpdateLogEvent] = []
        for await event in try session.updateLog(jobID: "relay-update-1") {
            events.append(event)
        }

        #expect(events == [.line("Updating daemon venv..."), .closed])
    }

    /// The same client connects again through the normal path, and its handshake reads the
    /// version the robot came back on.
    @Test("after the restart the session connects again and reads the new version")
    func reconnectsOverTheRelay() async {
        let session = session()
        let stub = RelayUpdateStub(versions: ["1.14.0", "1.15.1"])
        await session.connect(using: stub)

        let version = await session.reconnectAfterUpdate()

        #expect(version == "1.15.1")
        #expect(session.phase == .connected(RobotIdentity(
            hardwareID: "hw-relay",
            name: "kitchen",
            daemonVersion: "1.15.1"
        )))
        #expect(session.isRemote)
        #expect(stub.notedReturns == ["1.15.1"])
        #expect(stub.askedBudgets == [RobotSession.updateRestartBudget])
    }

    /// The stub answers that the robot came back, so without the check on the attempt the
    /// session would take the released robot again.
    @Test("a disconnect ends the wait, and the session stays disconnected")
    func disconnectEndsTheWait() async {
        let session = session()
        let stub = RelayUpdateStub(versions: ["1.14.0", "1.15.1"], staysAway: true)
        await session.connect(using: stub)
        let wait = Task { await session.reconnectAfterUpdate() }
        while stub.askedBudgets.isEmpty {
            try? await Task.sleep(for: .milliseconds(5))
        }

        let start = ContinuousClock.now
        session.disconnect()

        #expect(await wait.value == nil)
        // The robot stays away for 30 s, so the time is what proves the cancel.
        #expect(ContinuousClock.now - start < .seconds(15))
        #expect(session.phase == .idle)
        #expect(!session.isReconnectingAfterUpdate)
        #expect(stub.notedReturns == [nil])
    }

    @Test("a robot that does not come back reports no version")
    func reportsNoReturn() async {
        let session = session()
        let stub = RelayUpdateStub(versions: ["1.14.0"], comesBack: false)
        await session.connect(using: stub)

        #expect(await session.reconnectAfterUpdate() == nil)
        #expect(stub.notedReturns == [nil])
    }
}

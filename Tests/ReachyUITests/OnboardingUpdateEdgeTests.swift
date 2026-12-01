import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// The update step where Bluetooth and the network disagree: a version spelled two ways,
/// a daemon that does not say which robot it is, a link that drops, and a robot that
/// answers only with errors.
///
/// A suite of its own because `OnboardingUpdateTests` is near SwiftLint's type length limit.
@MainActor
@Suite("Onboarding — updating the robot, the edges", .timeLimit(.minutes(1)))
struct OnboardingUpdateEdgeTests {
    private nonisolated static let hardwareID = "a1b2c3d4e5f60718"
    private static let joinedAddress = "192.168.1.42"
    private static let installing = #"{"status":"in_progress","lines":12,"last":"Installing collected packages"}"#

    private static func check(current: String, latest: String) -> String {
        #"{"available":true,"current":"\#(current)","latest":"\#(latest)"}"#
    }

    private nonisolated static func reading(
        _ version: String,
        hardwareID: String? = Self.hardwareID
    ) -> RobotVersionReading {
        RobotVersionReading(hardwareID: hardwareID, version: version)
    }

    /// A robot that has joined a network and offers an update, with a step that waits in
    /// milliseconds. `probe` stands in for the network's handshake.
    private func updateStep(
        _ transport: StubBLETransport,
        probe: @escaping OnboardingUpdateModel.Probe,
        installBudget: Duration = .seconds(10),
        confirmBudget: Duration = .milliseconds(200)
    ) async throws -> (OnboardingModel, OnboardingUpdateModel) {
        transport.networkStatusAfterJoin = "CONNECTED [wlan0] \(Self.joinedAddress)"
        var linkConfiguration = BLELink.Configuration()
        linkConfiguration.joinPollInterval = .milliseconds(10)
        var configuration = OnboardingUpdateModel.Configuration()
        configuration.pollInterval = .milliseconds(10)
        configuration.confirmInterval = .milliseconds(10)
        configuration.installBudget = installBudget
        configuration.confirmBudget = confirmBudget
        let link = linkConfiguration
        let update = configuration
        let model = OnboardingModel(
            session: { BLELink(transport: transport, configuration: link) },
            update: { OnboardingUpdateModel(link: $0, probe: probe, preRelease: { false }, configuration: update) }
        )
        model.beginScan()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        await model.skipName()
        model.password = "hunter2"
        await model.join()
        await model.continueAfterJoin()
        return try (model, #require(model.update))
    }

    // MARK: - Which release

    @Test("a pre-release spelled the semver way and the PyPI way is one release")
    func readsBothSpellings() {
        #expect(OnboardingUpdateModel.isSameRelease("1.15.1rc1", "1.15.1-rc.1"))
        #expect(OnboardingUpdateModel.isSameRelease("1.10.0.dev0", "1.10.0-dev.0"))
        #expect(OnboardingUpdateModel.isSameRelease("1.15.1", "1.15.1"))
        #expect(OnboardingUpdateModel.isSameRelease("1.15.1rc1", "1.15.1") == false)
        #expect(OnboardingUpdateModel.isSameRelease("1.15.0", "1.15.1") == false)
    }

    /// `UPDATE_CHECK` says `1.15.1-rc.1`, and the old daemon, still installing after the
    /// link dropped, says `1.15.1rc1` over the network. That is no update.
    @Test("the old daemon's version in the other spelling is not a finished update")
    func doesNotFinishOnTheOtherSpelling() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.15.1-rc.1", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = [Self.installing]
        transport.dropsLinkAtUpdateInfo = 0
        let (_, update) = try await updateStep(
            transport,
            probe: { _ in Self.reading("1.15.1rc1") },
            installBudget: .milliseconds(50)
        )

        await update.install()

        #expect(update.state == .failed(SystemUpdateModel.stillReports("1.15.1rc1")))
    }

    // MARK: - Which robot

    /// While the robot restarts, another daemon can answer at `reachy-mini.local`, with a
    /// newer release and no hardware id. Its version is not this robot's.
    @Test("a daemon that does not say which robot it is does not confirm the update")
    func passesOverADaemonWithNoHardwareID() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Unknown job"]
        let (_, update) = try await updateStep(transport, probe: { address in
            address.host == "reachy-mini.local" ? Self.reading("1.15.1", hardwareID: nil) : nil
        })

        await update.install()

        #expect(update.state != .finished(version: "1.15.1"))
        guard case .failed = update.state else {
            Issue.record("expected a failure, got \(update.state)")
            return
        }
    }

    // MARK: - Following the install

    /// The Bluetooth service can fail to reach the daemon once while it installs. The old
    /// daemon still answers the network then, and its version is not a final answer.
    @Test("one reply that the daemon is unreachable is not a restart")
    func waitsOutOneUnreachableReply() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = [
            Self.installing, "ERROR: Daemon unreachable", Self.installing, "ERROR: Unknown job",
        ]
        // The old daemon answers until the new one forgot the job, the fourth reading.
        let (_, update) = try await updateStep(transport, probe: { _ in
            let readings = transport.writtenCommands.count { $0.hasPrefix("UPDATE_INFO") }
            return Self.reading(readings < 4 ? "1.8.3" : "1.15.1")
        })

        await update.install()

        #expect(update.state == .finished(version: "1.15.1"))
    }

    /// The link can drop a minute into a twenty-minute install. The robot installs on, so
    /// the network has the rest of the install budget to confirm it, not only the time
    /// a restart takes.
    @Test("a link that drops early leaves the robot the rest of its install budget")
    func waitsOutTheInstallAfterAnEarlyDrop() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = [Self.installing]
        transport.dropsLinkAtUpdateInfo = 0
        // The old daemon answers for 400 ms after the network is first asked, longer than
        // the time a restart takes here, and then the new one.
        let firstAsked = FirstCall()
        let (_, update) = try await updateStep(
            transport,
            probe: { _ in Self.reading(firstAsked.elapsed() < .milliseconds(400) ? "1.8.3" : "1.15.1") },
            installBudget: .seconds(5),
            confirmBudget: .milliseconds(100)
        )

        await update.install()

        #expect(update.state == .finished(version: "1.15.1"))
    }

    /// The robot answers each poll, and only with an error. Waiting out the budget ends on
    /// a failure too, so the time is part of the assertion (rule 7).
    @Test("a robot that answers only with errors says so before the budget runs out")
    func endsOnRepeatedErrors() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Info failed"]
        let budget = Duration.seconds(10)
        let (_, update) = try await updateStep(transport, probe: { _ in nil }, installBudget: budget)

        let start = ContinuousClock.now
        await update.install()

        #expect(update.state == .failed("Info failed"))
        #expect(ContinuousClock.now - start < budget / 2)
    }

    // MARK: - The install

    @Test("two taps on Update now start one install")
    func startsOneInstallForTwoTaps() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Unknown job"]
        let (_, update) = try await updateStep(transport, probe: { _ in Self.reading("1.15.1") })

        let first = Task { await update.install() }
        let second = Task { await update.install() }
        await first.value
        await second.value

        #expect(transport.writtenCommands.count { $0.hasPrefix("UPDATE_START") } == 1)
        #expect(update.state == .finished(version: "1.15.1"))
    }

    /// The new daemon restarted the Bluetooth service, and the phone was on another network
    /// until the confirmation ran out. Asking the robot over the dropped link again cannot
    /// confirm anything: the network can, once the phone is on the robot's network.
    @Test("Try again after an unconfirmed install asks the network, not Bluetooth")
    func confirmsAgainOverTheNetwork() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = [Self.installing]
        transport.dropsLinkAtUpdateInfo = 0
        let network = NetworkSwitch()
        let (model, update) = try await updateStep(
            transport,
            probe: { _ in network.isOn ? Self.reading("1.15.1") : nil },
            installBudget: .milliseconds(50)
        )
        await update.install()
        guard case .failed = update.state else {
            Issue.record("expected a failure, got \(update.state)")
            return
        }

        network.isOn = true
        await model.checkForUpdate()

        #expect(update.state == .finished(version: "1.15.1"))
        #expect(transport.writtenCommands.count { $0.hasPrefix("UPDATE_CHECK") } == 1)
    }
}

/// Whether the phone is on the robot's network yet.
private final class NetworkSwitch: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false

    var isOn: Bool {
        get { lock.withLock { on } }
        set { lock.withLock { on = newValue } }
    }
}

/// The time since the first call, which starts the clock.
private final class FirstCall: @unchecked Sendable {
    private let lock = NSLock()
    private var start: ContinuousClock.Instant?

    func elapsed() -> Duration {
        lock.withLock {
            let now = ContinuousClock.now
            let start = start ?? now
            self.start = start
            return start.duration(to: now)
        }
    }
}

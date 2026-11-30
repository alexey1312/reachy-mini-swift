import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// The update step: a factory robot on daemon 1.8.x is below this app's floor, so it is
/// updated over Bluetooth once it is on a network. Bluetooth starts and follows the job; the
/// version that the robot reports over the network afterwards is what says it worked.
///
/// A suite of its own because `OnboardingModelTests` is near SwiftLint's type length limit.
/// Every wait here is on a condition: an install runs to its end state before `install()`
/// returns, and the intervals are milliseconds so that nothing waits out a duration.
@MainActor
@Suite("Onboarding — updating the robot", .timeLimit(.minutes(1)))
struct OnboardingUpdateTests {
    private static let hardwareID = "a1b2c3d4e5f60718"
    private static let joinedAddress = "192.168.1.42"

    private static func check(current: String, latest: String, available: Bool = true) -> String {
        #"{"available":\#(available),"current":"\#(current)","latest":"\#(latest)"}"#
    }

    private static let installing = #"{"status":"in_progress","lines":12,"last":"Installing collected packages"}"#

    private func makeModel(
        _ transport: StubBLETransport,
        probe: VersionProbeScript = VersionProbeScript(),
        preRelease: Bool = false,
        confirmBudget: Duration = .seconds(10)
    ) -> OnboardingModel {
        var linkConfiguration = BLELink.Configuration()
        linkConfiguration.joinTimeout = .seconds(10)
        linkConfiguration.joinPollInterval = .milliseconds(10)
        var updateConfiguration = OnboardingUpdateModel.Configuration()
        updateConfiguration.pollInterval = .milliseconds(10)
        updateConfiguration.confirmInterval = .milliseconds(10)
        updateConfiguration.installBudget = .seconds(10)
        updateConfiguration.confirmBudget = confirmBudget
        let link = linkConfiguration
        let update = updateConfiguration
        return OnboardingModel(
            session: { BLELink(transport: transport, configuration: link) },
            update: { OnboardingUpdateModel(
                link: $0,
                probe: probe.probe,
                preRelease: { preRelease },
                configuration: update
            ) }
        )
    }

    /// Walks the flow to a robot that has just joined, which is where the update step opens.
    private func joinedModel(
        _ transport: StubBLETransport,
        probe: VersionProbeScript = VersionProbeScript(),
        preRelease: Bool = false,
        confirmBudget: Duration = .seconds(10)
    ) async -> OnboardingModel {
        transport.networkStatusAfterJoin = "CONNECTED [wlan0] \(Self.joinedAddress)"
        let model = makeModel(transport, probe: probe, preRelease: preRelease, confirmBudget: confirmBudget)
        model.beginScan()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        await model.skipName()
        model.password = "hunter2"
        await model.join()
        #expect(model.joinState == .joined)
        return model
    }

    private func updateCommands(_ transport: StubBLETransport) -> [String] {
        transport.writtenCommands.filter { $0.hasPrefix("UPDATE_CHECK") || $0.hasPrefix("UPDATE_START") }
    }

    // MARK: - The check

    @Test("an update for a robot that is new enough is offered, and may be skipped")
    func offersAnUpdate() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.14.0", latest: "1.15.1")
        let model = await joinedModel(transport)

        await model.continueAfterJoin()

        let update = try #require(model.update)
        #expect(model.step == .update)
        #expect(update.state == .available(current: "1.14.0", latest: "1.15.1"))
        #expect(update.isRequired == false)
        #expect(update.purpose == .offered)
        #expect(update.canSkip)

        model.continueToHandoff()

        #expect(model.step == .handoff)
    }

    /// Pollen's OS images v0.2.6 and v0.2.7 ship 1.8.2 and 1.8.3, and the gate refuses both.
    @Test("an update for a robot below the floor is required, and is not skipped")
    func requiresAnUpdate() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        let model = await joinedModel(transport)

        await model.continueAfterJoin()

        let update = try #require(model.update)
        #expect(model.step == .update)
        #expect(update.isRequired)
        #expect(update.purpose == .required)
        #expect(update.installed == "1.8.3")
        #expect(update.canSkip == false)
    }

    @Test("a robot that is up to date and new enough goes straight on to the handoff")
    func upToDateGoesOn() async {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.15.1", latest: "1.15.1", available: false)
        let model = await joinedModel(transport)

        await model.continueAfterJoin()

        #expect(model.step == .handoff)
        #expect(transport.writtenCommands.contains("UPDATE_CHECK"))
    }

    /// The newest release is still too old: nothing here can fix that, so the step says it
    /// and lets the reader finish setup.
    @Test("a robot below the floor with no newer release stays on the step and may go on")
    func deadEndStays() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.8.3", available: false)
        let model = await joinedModel(transport)

        await model.continueAfterJoin()

        let update = try #require(model.update)
        #expect(model.step == .update)
        #expect(update.state == .upToDate(current: "1.8.3"))
        #expect(update.canSkip)
    }

    @Test("a robot whose Bluetooth service has no update commands goes on to the handoff")
    func noUpdateCommandsGoesOn() async {
        let transport = StubBLETransport()
        let model = await joinedModel(transport)

        await model.continueAfterJoin()

        #expect(model.step == .handoff)
        #expect(model.update?.isUnsupported == true)
    }

    @Test("a robot that was already on a network is asked as well")
    func alreadyOnANetworkIsAsked() async {
        let transport = StubBLETransport(networkStatus: "CONNECTED [wlan0] 192.168.1.7")
        transport.updateCheckReply = Self.check(current: "1.8.2", latest: "1.15.1")
        let model = makeModel(transport)
        model.beginScan()
        await model.connect(to: UUID())
        model.pinInput = transport.pin
        await model.submitPIN()
        await model.skipName()

        await model.skipNetwork()

        #expect(model.step == .update)
        #expect(model.update?.isRequired == true)
    }

    @Test("a check that failed may be tried again or skipped")
    func failedCheck() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = "ERROR: Daemon unreachable"
        let model = await joinedModel(transport)

        await model.continueAfterJoin()

        let update = try #require(model.update)
        #expect(update.state == .failed(BLECommandError.daemonUnreachable.errorDescription ?? ""))
        #expect(update.canSkip)

        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        await model.checkForUpdate()

        #expect(update.state == .available(current: "1.8.3", latest: "1.15.1"))
    }

    /// The join and the reader's time on the screens can outlast the robot's 300 s session.
    @Test("a session that ran out before the check is opened again with the same code")
    func renewsTheSession() async {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        let model = await joinedModel(transport)
        transport.sessionEnded = true

        await model.continueAfterJoin()

        #expect(model.update?.state == .available(current: "1.8.3", latest: "1.15.1"))
        #expect(Array(transport.writtenCommands.suffix(3)) == ["UPDATE_CHECK", "PIN_\(transport.pin)", "UPDATE_CHECK"])
    }

    // MARK: - The pre-release channel

    @Test("a robot that echoes PRE is asked the stable question, and installs the stable release")
    func preReleaseFallsBack() async {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Daemon unreachable"]
        let probe = VersionProbeScript([Self.joinedAddress: [.init(hardwareID: Self.hardwareID, version: "1.15.1")]])
        let model = await joinedModel(transport, probe: probe, preRelease: true)
        await model.continueAfterJoin()

        await model.update?.install()

        #expect(updateCommands(transport) == ["UPDATE_CHECK PRE", "UPDATE_CHECK", "UPDATE_START"])
    }

    @Test("a robot that answers PRE installs from the same channel it was asked about")
    func preReleaseUnderstood() async {
        let transport = StubBLETransport()
        transport.understandsPreRelease = true
        transport.updateCheckReply = Self.check(current: "1.15.1", latest: "1.16.0rc1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Daemon unreachable"]
        let probe = VersionProbeScript([Self.joinedAddress: [.init(hardwareID: Self.hardwareID, version: "1.16.0rc1")]])
        let model = await joinedModel(transport, probe: probe, preRelease: true)
        await model.continueAfterJoin()

        await model.update?.install()

        #expect(updateCommands(transport) == ["UPDATE_CHECK PRE", "UPDATE_START PRE"])
        #expect(model.update?.state == .finished(version: "1.16.0rc1"))
    }

    // MARK: - The install

    @Test("an install is followed over Bluetooth and confirmed by the version the network reads")
    func installsAndConfirms() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = [Self.installing, "ERROR: Daemon unreachable"]
        // The daemon is down for a moment, then answers on the new release.
        let probe = VersionProbeScript([
            Self.joinedAddress: [nil, .init(hardwareID: Self.hardwareID, version: "1.15.1")],
        ])
        let model = await joinedModel(transport, probe: probe)
        await model.continueAfterJoin()
        let update = try #require(model.update)

        await update.install()

        #expect(update.state == .finished(version: "1.15.1"))
        #expect(update.lastLine == "Installing collected packages")
        #expect(transport.writtenCommands.contains("UPDATE_INFO job1"))
        #expect(probe.askedHosts.first == Self.joinedAddress)

        model.continueToHandoff()

        #expect(model.step == .handoff)
        #expect(model.finish().address == RobotAddress(parsing: Self.joinedAddress))
    }

    @Test("a job the robot reports as failed ends the install, and the network is not asked")
    func failedJob() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = [Self.installing, #"{"status":"failed","lines":40,"last":"ERROR: No matching"}"#]
        let probe = VersionProbeScript()
        let model = await joinedModel(transport, probe: probe)
        await model.continueAfterJoin()
        let update = try #require(model.update)

        await update.install()

        #expect(update.state == .failed(SystemUpdateModel.reportedFailure))
        #expect(probe.askedHosts.isEmpty)
        #expect(update.canSkip == true)
    }

    @Test("a start the robot refuses keeps the robot's own sentence")
    func refusedStart() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "ERROR: No update available or already in progress"
        let model = await joinedModel(transport)
        await model.continueAfterJoin()
        let update = try #require(model.update)

        await update.install()

        #expect(update.state == .failed("No update available or already in progress"))
    }

    /// Bluetooth saw the daemon go, so a daemon back on the same release is the answer.
    /// The probe would answer the new release next, which is what tells this rule from
    /// the wait in `linkDropWaitsForTheNewVersion`: both end on the same sentence otherwise.
    @Test("a robot that restarted on the same release says so at once")
    func sameVersionAfterTheRestart() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Unknown job"]
        let probe = VersionProbeScript([Self.joinedAddress: [
            .init(hardwareID: Self.hardwareID, version: "1.8.3"),
            .init(hardwareID: Self.hardwareID, version: "1.15.1"),
        ]])
        let model = await joinedModel(transport, probe: probe)
        await model.continueAfterJoin()
        let update = try #require(model.update)

        await update.install()

        #expect(update.state == .failed(SystemUpdateModel.stillReports("1.8.3")))
    }

    /// The new daemon replaces the Bluetooth service and restarts it, so the link can drop
    /// before Bluetooth sees the daemon go. The old daemon may still be installing then.
    @Test("a link that drops leaves the network to wait for a new release")
    func linkDropWaitsForTheNewVersion() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = [Self.installing]
        transport.dropsLinkAtUpdateInfo = 1
        let old = RobotVersionReading(hardwareID: Self.hardwareID, version: "1.8.3")
        let probe = VersionProbeScript([
            Self.joinedAddress: [old, old, .init(hardwareID: Self.hardwareID, version: "1.15.1")],
        ])
        let model = await joinedModel(transport, probe: probe)
        await model.continueAfterJoin()
        let update = try #require(model.update)

        await update.install()

        #expect(update.state == .finished(version: "1.15.1"))
        #expect(probe.askedHosts.count(where: { $0 == Self.joinedAddress }) == 3)
    }

    /// Rule 4: two robots on one network can answer at one address, or at the one name.
    @Test("another robot that answers on the network is passed over")
    func passesOverAnotherRobot() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Daemon unreachable"]
        let probe = VersionProbeScript([
            Self.joinedAddress: [.init(hardwareID: "ffffffffffffffff", version: "1.15.1")],
            "reachy-mini.local": [.init(hardwareID: Self.hardwareID, version: "1.15.0")],
        ])
        let model = await joinedModel(transport, probe: probe)
        await model.continueAfterJoin()
        let update = try #require(model.update)

        await update.install()

        #expect(update.state == .finished(version: "1.15.0"))
    }

    @Test("a robot the network never reaches is not reported as updated")
    func unreachableRobot() async throws {
        let transport = StubBLETransport()
        transport.updateCheckReply = Self.check(current: "1.8.3", latest: "1.15.1")
        transport.updateStartReply = "OK: Update started job1"
        transport.updateInfoReplies = ["ERROR: Daemon unreachable"]
        let model = await joinedModel(transport, confirmBudget: .milliseconds(200))
        await model.continueAfterJoin()
        let update = try #require(model.update)

        await update.install()

        guard case let .failed(message) = update.state else {
            Issue.record("expected a failure, got \(update.state)")
            return
        }
        #expect(message != SystemUpdateModel.stillReports("1.8.3"))
        #expect(update.canSkip)
    }
}

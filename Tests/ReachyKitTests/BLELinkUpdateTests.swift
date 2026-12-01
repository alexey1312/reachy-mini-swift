import Foundation
@testable import ReachyKit
import Testing

/// The robot's own update over Bluetooth. Every proxied reply here acks `OK: working` and
/// then notifies, the way `_run_async` delivers it, so the pump's two-phase path is the one
/// these go through.
@MainActor
@Suite("BLE link — updating the robot", .timeLimit(.minutes(1)))
struct BLELinkUpdateTests {
    private static let available = #"{"available":true,"current":"1.8.3","latest":"1.15.1"}"#
    private static let notConnected = "ERROR: Not connected. Please authenticate first."

    @Test("a check reads both versions and remembers that it asked the stable question")
    func checksForAnUpdate() async throws {
        let transport = FakeBLETransport()
        transport.script("UPDATE_CHECK", read: "OK: working", notify: Self.available)

        let check = try await BLELink(transport: transport).checkForUpdate(preRelease: false)

        #expect(check == BLEUpdateCheck(
            availability: .available(current: "1.8.3", latest: "1.15.1"),
            preRelease: false
        ))
        #expect(transport.writtenCommands == ["UPDATE_CHECK"])
    }

    /// A robot from before 1.10.0 matches `UPDATE_CHECK` exactly and echoes the rest back.
    @Test("a robot that echoes PRE is asked the stable question, and the install follows it")
    func fallsBackFromThePreReleaseChannel() async throws {
        let transport = FakeBLETransport()
        transport.script("UPDATE_CHECK PRE", read: "ECHO: UPDATE_CHECK PRE")
        transport.script("UPDATE_CHECK", read: "OK: working", notify: Self.available)
        let link = BLELink(transport: transport)

        let check = try #require(try await link.checkForUpdate(preRelease: true))

        #expect(check.preRelease == false)
        #expect(check.availability == .available(current: "1.8.3", latest: "1.15.1"))
        #expect(transport.writtenCommands == ["UPDATE_CHECK PRE", "UPDATE_CHECK"])
    }

    @Test("a robot from 1.10.0 is asked the pre-release question and answers it")
    func asksThePreReleaseQuestion() async throws {
        let transport = FakeBLETransport()
        transport.script(
            "UPDATE_CHECK PRE",
            read: "OK: working",
            notify: #"{"available":true,"current":"1.15.1","latest":"1.16.0rc1"}"#
        )

        let check = try #require(try await BLELink(transport: transport).checkForUpdate(preRelease: true))

        #expect(check.preRelease)
        #expect(transport.writtenCommands == ["UPDATE_CHECK PRE"])
    }

    /// The Bluetooth service of 1.8.0 and 1.8.1 has neither the update commands nor the
    /// sealed Wi-Fi join, so only a robot already on a network can reach this.
    @Test("a robot with no update commands answers nil rather than a failure")
    func olderServiceHasNoUpdate() async throws {
        let transport = FakeBLETransport()

        let check = try await BLELink(transport: transport).checkForUpdate(preRelease: true)

        #expect(check == nil)
        #expect(transport.writtenCommands == ["UPDATE_CHECK PRE", "UPDATE_CHECK"])
    }

    /// Read as up to date, an offer with no version skips an update the robot reports, on a
    /// robot new enough that the step has nothing else to show.
    @Test("an update offered without a version is not read as up to date")
    func refusesAnOfferWithoutAVersion() {
        #expect(throws: BLEUpdateReply.unreadable) {
            _ = try BLEUpdateReply.availability(in: #"{"available":true,"current":"1.14.0","latest":null}"#)
        }
        #expect(throws: BLEUpdateReply.unreadable) {
            _ = try BLEUpdateReply.availability(in: #"{"available":true,"current":"1.14.0","latest":""}"#)
        }
        #expect(
            (try? BLEUpdateReply.availability(in: #"{"available":false,"current":"1.14.0","latest":null}"#))
                == .upToDate(current: "1.14.0")
        )
    }

    @Test("a check while an update runs says so")
    func checkDuringAnUpdate() async {
        let transport = FakeBLETransport()
        transport.script("UPDATE_CHECK", read: "OK: working", notify: "ERROR: Update in progress")

        await #expect(throws: BLECommandError.updateInProgress) {
            _ = try await BLELink(transport: transport).checkForUpdate(preRelease: false)
        }
    }

    @Test("the start hands back the daemon's job id, on the stable channel after a PRE echo")
    func startsTheUpdate() async throws {
        let transport = FakeBLETransport()
        transport.script("UPDATE_START PRE", read: "ECHO: UPDATE_START PRE")
        transport.script("UPDATE_START", read: "OK: working", notify: "OK: Update started 2b7e4f0a")

        let jobID = try await BLELink(transport: transport).startUpdate(preRelease: true)

        #expect(jobID == "2b7e4f0a")
        #expect(transport.writtenCommands == ["UPDATE_START PRE", "UPDATE_START"])
    }

    @Test("a start the daemon refuses keeps the robot's own sentence")
    func refusedStart() async {
        let transport = FakeBLETransport()
        transport.script(
            "UPDATE_START",
            read: "OK: working",
            notify: "ERROR: No update available or already in progress"
        )

        await #expect(throws: BLECommandError.other("No update available or already in progress")) {
            _ = try await BLELink(transport: transport).startUpdate(preRelease: false)
        }
    }

    @Test("a job reading carries the installer's last line")
    func readsProgress() async throws {
        let transport = FakeBLETransport()
        transport.script(
            "UPDATE_INFO job1",
            read: "OK: working",
            notify: #"{"status":"in_progress","lines":7,"last":"Downloading reachy_mini-1.15.1"}"#
        )

        let reading = try await BLELink(transport: transport).updateProgress(jobID: "job1")

        #expect(reading == .job(status: .inProgress, lines: 7, lastLine: "Downloading reachy_mini-1.15.1"))
    }

    /// The restart takes the in-memory register with it: first the daemon does not answer
    /// on localhost, then the new one does not know the job.
    @Test("a daemon that is gone, or that forgot the job, reads as gone", arguments: [
        "ERROR: Daemon unreachable",
        "ERROR: Unknown job",
    ])
    func readsTheRestart(reply: String) async throws {
        let transport = FakeBLETransport()
        transport.script("UPDATE_INFO job1", read: "OK: working", notify: reply)

        let reading = try await BLELink(transport: transport).updateProgress(jobID: "job1")

        #expect(reading == .daemonGone)
    }

    /// An update runs for 10 to 20 minutes and the robot's session for 300 s.
    @Test("a session that ran out is opened again with the code entered on this link")
    func renewsTheSession() async throws {
        let transport = FakeBLETransport()
        transport.script("PIN_4A7f9", read: "OK: Connected")
        transport.script("UPDATE_INFO job1", replies: [
            .init(read: Self.notConnected),
            .init(read: "OK: working", notify: #"{"status":"in_progress","lines":9,"last":"Installing"}"#),
        ])
        let link = BLELink(transport: transport)
        #expect(await link.authenticate("4A7f9"))

        let reading = try await link.updateProgress(jobID: "job1")

        #expect(reading == .job(status: .inProgress, lines: 9, lastLine: "Installing"))
        #expect(transport.writtenCommands == ["PIN_4A7f9", "UPDATE_INFO job1", "PIN_4A7f9", "UPDATE_INFO job1"])
        #expect(link.pin.isAuthenticated())
    }

    @Test("without a code on this link the refusal goes back to the caller")
    func doesNotRenewWithoutACode() async {
        let transport = FakeBLETransport()
        transport.script("UPDATE_INFO job1", read: Self.notConnected)
        let link = BLELink(transport: transport)

        await #expect(throws: BLECommandError.notAuthenticated) {
            _ = try await link.updateProgress(jobID: "job1")
        }
        #expect(transport.writtenCommands == ["UPDATE_INFO job1"])
        #expect(link.pin.isAuthenticated() == false)
    }
}

import Foundation
@testable import ReachyKit
import Testing

/// The journal is read after a session dropped, often in a bug report. So it must keep
/// the right incidents, keep no more than it promises, and leak nothing that names
/// the reader's network or account.
@MainActor
@Suite("Connection journal")
struct ConnectionJournalTests {
    private let robot = RobotIdentity(hardwareID: "hw-1", name: "Reachy Mini", daemonVersion: "1.15.1")
    private let epoch = Date(timeIntervalSince1970: 0)

    // MARK: - The session's phases

    @Test("a connected session that becomes unreachable degrades the link")
    func degradesOnUnreachable() {
        #expect(SessionIncidentFeed.report(from: .connected(robot), to: .unreachable(robot)) == .init(.linkDegraded))
    }

    @Test("an unreachable session that answers again recovers the link")
    func recoversFromUnreachable() {
        #expect(SessionIncidentFeed.report(from: .unreachable(robot), to: .connected(robot)) == .init(.linkRecovered))
    }

    @Test("a first connect is not a recovery")
    func firstConnectIsNotARecovery() {
        #expect(SessionIncidentFeed.report(from: .connecting(.checkingBackend(robot)), to: .connected(robot)) == nil)
        #expect(SessionIncidentFeed.report(from: .connecting(.handshaking), to: .connecting(.checkingBackend(robot)))
            == nil)
    }

    @Test("a connect writes a note with the link and the daemon version")
    func connectWritesANote() {
        let note = SessionIncidentFeed.connectNote(
            from: .connecting(.checkingBackend(robot)),
            to: .connected(robot),
            link: "relay"
        )
        #expect(note == .init(.note, detail: "Connected over relay, daemon 1.15.1."))
        let unknown = RobotIdentity(hardwareID: "hw-2")
        #expect(SessionIncidentFeed.connectNote(from: .idle, to: .connected(unknown), link: "lan")
            == .init(.note, detail: "Connected over lan, daemon unknown."))
    }

    @Test("a recovery, a change while connected and a drop write no connect note")
    func onlyAConnectWritesTheNote() {
        #expect(SessionIncidentFeed.connectNote(from: .unreachable(robot), to: .connected(robot), link: "lan") == nil)
        #expect(SessionIncidentFeed.connectNote(from: .connected(robot), to: .connected(robot), link: "lan") == nil)
        #expect(SessionIncidentFeed.connectNote(from: .connected(robot), to: .unreachable(robot), link: "lan") == nil)
        #expect(SessionIncidentFeed.connectNote(from: .connecting(.handshaking), to: .idle, link: "lan") == nil)
    }

    @Test("a disconnect and a failed attempt record nothing")
    func choicesRecordNothing() {
        let failed = RobotSession.ConnectionPhase.connecting(.failed(.connect, message: "refused"))
        #expect(SessionIncidentFeed.report(from: .connected(robot), to: .idle) == nil)
        #expect(SessionIncidentFeed.report(from: .unreachable(robot), to: .idle) == nil)
        #expect(SessionIncidentFeed.report(from: .connecting(.handshaking), to: failed) == nil)
        #expect(SessionIncidentFeed.report(from: .idle, to: .connecting(.handshaking)) == nil)
    }

    // MARK: - The journal

    @Test("the journal keeps the newest fifty, oldest first")
    func keepsTheNewestFifty() {
        let journal = ConnectionJournal()
        for second in 0 ..< 60 {
            journal.record(.note, detail: "\(second)", at: epoch.addingTimeInterval(TimeInterval(second)))
        }

        #expect(journal.incidents.count == ConnectionJournal.capacity)
        #expect(journal.incidents.first?.detail == "10")
        #expect(journal.incidents.last?.detail == "59")
        #expect(Set(journal.incidents.map(\.id)).count == ConnectionJournal.capacity)
    }

    @Test("a note goes through the same scrub as every other detail")
    func noteIsScrubbed() {
        let journal = ConnectionJournal()
        journal.note("relay at 192.168.1.42 reopened", at: epoch)

        #expect(journal.incidents == [
            ConnectionIncident(id: 0, kind: .note, date: epoch, detail: "relay at <address> reopened"),
        ])
    }

    @Test("a detail is cut at three hundred characters, with an ellipsis")
    func capsTheDetail() throws {
        let cut = try #require(ConnectionJournal.cleaned(String(repeating: "a", count: 1000)))

        #expect(cut.count == ConnectionJournal.detailLimit)
        #expect(cut.hasSuffix("…"))
        #expect(ConnectionJournal.cleaned(String(repeating: "b", count: 300)) == String(repeating: "b", count: 300))
    }

    @Test("an address at the cut is scrubbed before the cut, not left half there")
    func scrubsBeforeTheCut() throws {
        let text = String(repeating: "x", count: 295) + " 10.0.0.1"
        let cut = try #require(ConnectionJournal.cleaned(text))

        #expect(!cut.contains("10.0"))
        #expect(cut.count == ConnectionJournal.detailLimit)
    }

    @Test("a detail is kept on one line, and an empty one is none")
    func keepsOneLine() {
        #expect(ConnectionJournal
            .cleaned("Process exited\n  Traceback:\n\n  boom ") == "Process exited Traceback: boom")
        #expect(ConnectionJournal.cleaned(" \n ") == nil)
        #expect(ConnectionJournal.cleaned(nil) == nil)
    }

    // MARK: - The scrub

    @Test(
        "the scrub removes addresses, local names and tokens",
        arguments: [
            ("Could not connect to 192.168.1.42:8443", "Could not connect to <address>:8443"),
            ("stopped at 10.0.0.7.", "stopped at <address>."),
            ("peer fe80::1c2b:3d4e%en0 failed", "peer <address> failed"),
            ("dial [2001:db8::7]:8000", "dial [<address>]:8000"),
            ("peer:2001:db8::42 lost", "peer:<address> lost"),
            ("remote=fe80::1%en0", "remote=<address>"),
            ("host 2001:0db8:85a3:0000:0000:8a2e:0370:7334 lost", "host <address> lost"),
            ("loopback ::1 refused", "loopback <address> refused"),
            ("mapped ::ffff:192.168.1.42", "mapped ::ffff:<address>"),
            ("reachy-mini.local refused", "<host> refused"),
            ("at Reachy-Mini.LOCAL:8000", "at <host>:8000"),
            ("token hf_AbCdEf0123456789xyzXYZ0123456789 expired", "token <token> expired"),
            ("Bearer hf_abcdefgh", "Bearer <token>"),
        ]
    )
    func scrubs(text: String, expected: String) {
        #expect(IncidentScrubber.scrub(text) == expected)
    }

    @Test(
        "the scrub leaves times, versions and route names alone",
        arguments: [
            "daemon 1.15.1 at 12:34:56",
            "version 1.2.3.4.5",
            "GET /api/hf_auth/status",
            "robot_stopping",
            "reachy-mini.localhost",
            "std::string",
        ]
    )
    func leavesTheRest(text: String) {
        #expect(IncidentScrubber.scrub(text) == text)
    }
}

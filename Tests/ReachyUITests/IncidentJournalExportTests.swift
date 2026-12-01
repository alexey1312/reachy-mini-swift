import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// The exported journal is read away from the device, so it has to say which app and
/// which robot software wrote it, and it must carry no address.
@MainActor
@Suite("Incident journal export")
struct IncidentJournalExportTests {
    private let epoch = Date(timeIntervalSince1970: 0)
    private let app = AppVersion(version: "0.7.7", build: "318")

    @Test("the text opens with the app and daemon versions, then one line per incident, oldest first")
    func exportText() {
        let journal = ConnectionJournal()
        journal.record(.linkDegraded, at: epoch)
        journal.record(.sessionEnded, detail: "The robot is shutting down.", at: epoch.addingTimeInterval(61))
        let export = IncidentJournalExport(
            incidents: journal.incidents,
            app: app,
            daemonVersion: "1.15.1",
            link: "relay"
        )

        let text = export.text(exportedAt: epoch.addingTimeInterval(3600))

        #expect(text == """
        # Reachy Mini connection journal
        # app: 0.7.7 (318)
        # daemon: 1.15.1
        # link: relay
        # exported: 1970-01-01T01:00:00Z
        # incidents: 2
        1970-01-01T00:00:00Z link-degraded
        1970-01-01T00:01:01Z session-ended: The robot is shutting down.

        """)
    }

    @Test("a missing version says so rather than leaving the field empty")
    func missingVersions() {
        let export = IncidentJournalExport(
            incidents: [],
            app: AppVersion(version: nil, build: nil),
            daemonVersion: nil,
            link: "none"
        )

        let text = export.text(exportedAt: epoch)

        #expect(text.contains("# app: unknown\n# daemon: unknown\n"))
        #expect(text.hasSuffix("# incidents: 0\n"))
    }

    @Test("a daemon version goes through the scrub, as every detail does")
    func versionIsScrubbed() {
        let export = IncidentJournalExport(
            incidents: [],
            app: app,
            daemonVersion: "1.15.1+lab-mini.local",
            link: "lan"
        )

        let text = export.text(exportedAt: epoch)

        #expect(text.contains("# daemon: 1.15.1+<host>\n"))
        #expect(!text.contains("lab-mini"))
    }

    @Test("a LAN session names its kind of link and never its address")
    func linkCarriesNoAddress() {
        let session = RobotSession.preview(address: RobotAddress(host: "192.168.1.42"))
        let export = IncidentJournalExport(journal: ConnectionJournal(), app: app, session: session)

        let text = export.text(exportedAt: epoch)

        #expect(text.contains("# link: lan\n"))
        #expect(!text.contains("192.168"))
        #expect(text.contains("# daemon: \(RobotIdentity.preview.daemonVersion ?? "")\n"))
    }

    @Test("the file name carries a sortable UTC stamp")
    func filename() {
        let export = IncidentJournalExport(incidents: [], app: app, daemonVersion: nil, link: "none")

        #expect(export.filename(exportedAt: epoch) == "reachy-journal-19700101T000000.txt")
    }

    @Test("the version reads as the bundle states it")
    func versionText() {
        #expect(AppVersion(version: "0.7.7", build: "318").text == "0.7.7 (318)")
        #expect(AppVersion(version: "0.7.7", build: nil).text == "0.7.7")
        #expect(AppVersion(version: nil, build: nil).text == nil)
    }
}

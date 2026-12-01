import CoreTransferable
import Foundation
import ReachyKit
import UniformTypeIdentifiers

/// The connection journal as plain text, for Copy and for the share sheet.
///
/// `LogExport`'s shape, and its file-name stamp: a snapshot of values that is cheap to
/// rebuild on every render, written out only when somebody shares. The text is a log,
/// not copy — English kind names and UTC times, so a report reads the same from any
/// device in any language. Every detail in it was scrubbed when it was recorded.
struct IncidentJournalExport: Transferable, Sendable {
    /// Oldest first, which is the order a log is read in.
    let incidents: [ConnectionIncident]
    let app: AppVersion
    let daemonVersion: String?
    let link: String

    @MainActor
    init(journal: ConnectionJournal, app: AppVersion, session: RobotSession) {
        self.init(
            incidents: journal.incidents,
            app: app,
            daemonVersion: session.connectedIdentity?.daemonVersion,
            link: Self.linkName(for: session.link)
        )
    }

    init(incidents: [ConnectionIncident], app: AppVersion, daemonVersion: String?, link: String) {
        self.incidents = incidents
        self.app = app
        self.daemonVersion = daemonVersion
        self.link = link
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { export in
            Data(export.text(exportedAt: .now).utf8)
        }
        .suggestedFileName { $0.filename(exportedAt: .now) }
    }

    /// The header names the app and the robot's software first, because a journal is
    /// read away from the device that wrote it. The daemon version goes through the
    /// scrub as every detail does: a local build can carry a host name in its version.
    func text(exportedAt: Date) -> String {
        let header = """
        # Reachy Mini connection journal
        # app: \(app.text ?? Self.missing)
        # daemon: \(daemonVersion.map(IncidentScrubber.scrub) ?? Self.missing)
        # link: \(link)
        # exported: \(exportedAt.formatted(.iso8601))
        # incidents: \(incidents.count)
        """
        let lines = incidents.map { incident in
            let stamp = incident.date.formatted(.iso8601)
            guard let detail = incident.detail else { return "\(stamp) \(incident.kind.rawValue)" }
            return "\(stamp) \(incident.kind.rawValue): \(detail)"
        }
        return ([header] + lines).joined(separator: "\n") + "\n"
    }

    /// What a header field says when it has no value. A log token, like the kind
    /// names, and not copy for a reader to translate.
    private static let missing = "unknown"

    func filename(exportedAt: Date) -> String {
        "reachy-journal-\(exportedAt.formatted(LogExport.stamp)).txt"
    }

    /// The kind of link and never its address: a LAN link carries one, and the
    /// journal keeps none.
    static func linkName(for link: RobotSession.Link) -> String {
        switch link {
        case .none: "none"
        case .lan: "lan"
        case .remote: "relay"
        case .simulated: "simulator"
        }
    }
}

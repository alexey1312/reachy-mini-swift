import Foundation
import Observation

/// The app's own record of what happened to its connection, so that a dropped
/// session leaves something to read afterwards.
///
/// **Memory only, and that is deliberate.** The journal lives as long as the process
/// and no longer, so it needs no file, no `JSONCodec.stored` schema and no migration,
/// and nothing it holds outlives the reader's own session with the app.
///
/// **One journal for the process, `shared`.** Two kinds of writer feed it: the root's
/// phase observer (`RootIncidentFeed` in `ReachyUI`) and code deep in the transport
/// that knows more than a phase change can tell — the relay's recovery, through
/// `note(_:)`. That code has no path to a root view's state, so a journal owned there
/// would be out of its reach. A test or a preview builds a journal of its own.
@MainActor
@Observable
public final class ConnectionJournal {
    /// How many incidents the journal keeps. A new one past this drops the oldest.
    public nonisolated static let capacity = 50
    /// The longest detail, in characters, after the scrub.
    public nonisolated static let detailLimit = 300

    public static let shared = ConnectionJournal()

    /// Oldest first, at most `capacity` of them.
    public private(set) var incidents: [ConnectionIncident] = []
    private var nextID = 0

    public init() {}

    public func record(_ report: ConnectionIncident.Report, at date: Date = .now) {
        record(report.kind, detail: report.detail, at: date)
    }

    public func record(_ kind: ConnectionIncident.Kind, detail: String? = nil, at date: Date = .now) {
        incidents.append(ConnectionIncident(id: nextID, kind: kind, date: date, detail: Self.cleaned(detail)))
        nextID += 1
        if incidents.count > Self.capacity {
            incidents.removeFirst(incidents.count - Self.capacity)
        }
    }

    /// Free text from code that knows why something happened. It goes through the
    /// same scrub and the same cap as every other detail.
    public func note(_ text: String, at date: Date = .now) {
        record(.note, detail: text, at: date)
    }

    /// Scrubbed, on one line, and at most `detailLimit` characters, with an ellipsis
    /// where it was cut. `nil` when nothing is left to say.
    ///
    /// The scrub comes before the cut: a cut first could leave half an address that
    /// no pattern recognises any more.
    nonisolated static func cleaned(_ detail: String?) -> String? {
        guard let detail else { return nil }
        let line = IncidentScrubber.scrub(detail)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !line.isEmpty else { return nil }
        guard line.count > detailLimit else { return line }
        return String(line.prefix(detailLimit - 1)) + "…"
    }
}

#if DEBUG
    public extension ConnectionJournal {
        /// A journal that already holds these reports, one every `spacing` from
        /// `start`, oldest first. The default start is fixed, so a capture of the
        /// screen draws the same times on every run.
        static func preview(
            _ reports: [ConnectionIncident.Report] = [],
            from start: Date = Date(timeIntervalSince1970: 1_795_000_000),
            spacing: Duration = .seconds(47)
        ) -> ConnectionJournal {
            let journal = ConnectionJournal()
            let step = TimeInterval(spacing.components.seconds)
            for (index, report) in reports.enumerated() {
                journal.record(report, at: start.addingTimeInterval(step * TimeInterval(index)))
            }
            return journal
        }
    }
#endif

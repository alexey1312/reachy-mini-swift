import ReachyDesign
import ReachyKit
import SwiftUI

/// The versions a bug report needs, and what happened to the connection.
///
/// No model, by the threshold this target keeps: the screen calls nothing, reports no
/// failure and reads nothing back. It draws the journal and the session as they are,
/// and the text it copies and shares is a value (`IncidentJournalExport`) the tests
/// hold directly.
struct DiagnosticsScreen: View {
    let session: RobotSession
    let journal: ConnectionJournal
    let app: AppVersion

    /// `nil` and resolved here, because a default argument is evaluated in a
    /// nonisolated context and `ConnectionJournal.shared` is main-actor state.
    @MainActor
    init(session: RobotSession, journal: ConnectionJournal? = nil, app: AppVersion? = nil) {
        self.session = session
        self.journal = journal ?? .shared
        self.app = app ?? .current
    }

    var body: some View {
        Form {
            Section(.reachy("App")) {
                LabeledContent(.reachy("Version"), value: app.text ?? "—")
            }
            Section(.reachy("Robot")) {
                LabeledContent(.reachy("Software version"), value: session.connectedIdentity?.daemonVersion ?? "—")
                LabeledContent(.reachy("Connection"), value: ConnectionLinkCaption.kind(for: session.link))
            }
            Section {
                incidentRows
            } header: {
                Text(.reachy("Incidents"))
            } footer: {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The app keeps its recent connection incidents until it quits. Addresses, local host names and tokens are removed from them."
                    )
                )
            }
        }
        .formStyle(.grouped)
        .navigationTitle(.reachy("About & diagnostics"))
        .toolbar { toolbarContent }
    }

    @ViewBuilder
    private var incidentRows: some View {
        if journal.incidents.isEmpty {
            Text(.reachy("No incidents since the app started."))
                .foregroundStyle(.secondary)
        } else {
            // Newest first: a reader comes here just after something went wrong.
            ForEach(journal.incidents.reversed()) { incident in
                ConnectionIncidentRow(incident: incident)
            }
        }
    }

    /// Disabled with no incidents, as the log console's Export and Copy all are with
    /// an empty console.
    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Button(.reachy("Copy"), systemImage: "doc.on.doc") {
                Clipboard.copy(export.text(exportedAt: .now))
            }
            .disabled(journal.incidents.isEmpty)
            ShareLink(item: export, preview: SharePreview(.reachy("Connection journal"))) {
                Label(.reachy("Export"), systemImage: "square.and.arrow.up")
            }
            .disabled(journal.incidents.isEmpty)
        }
    }

    private var export: IncidentJournalExport {
        IncidentJournalExport(journal: journal, app: app, session: session)
    }
}

/// One incident: what happened, when, and the detail when there is one.
struct ConnectionIncidentRow: View {
    let incident: ConnectionIncident

    /// From the environment and not from the device, so a capture can pin both and
    /// draw the same time on every machine.
    @Environment(\.locale) private var locale
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(ConnectionIncidentCaption.title(for: incident.kind))
                Text(incident.date.formatted(stampStyle))
                    .font(Typography.status)
                    .foregroundStyle(.secondary)
                if let detail = incident.detail {
                    Text(detail)
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: ConnectionIncidentCaption.systemImage(for: incident.kind))
        }
        .accessibilityElement(children: .combine)
    }

    private var stampStyle: Date.FormatStyle {
        Date.FormatStyle(locale: locale, timeZone: timeZone)
            .month(.abbreviated).day().hour().minute().second()
    }
}

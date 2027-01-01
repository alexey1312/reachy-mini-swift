import CoreTransferable
import ReachyDesign
import ReachyKit
import SwiftUI
import UniformTypeIdentifiers

/// The results, and the whole text that leaves with a share.
///
/// The text is on the screen and not behind a button, because the owner decides what to
/// send. Nothing here sends anything: Share opens the system's sheet, and Copy fills the
/// clipboard.
struct RobotCheckReportScreen: View {
    let model: RobotCheckModel

    private var plan: RobotCheckPlan {
        model.plan
    }

    var body: some View {
        Form {
            if case let .notRestored(reason) = plan.restoration {
                Section {
                    Label(
                        .reachy("The robot is not in the position it had before the check."),
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(Tone.warning.style)
                } footer: {
                    Text(RobotCheckCaption.text(for: reason))
                }
            }
            results
            if let faults = plan.faults {
                MotorFaultRows(faults: faults)
            }
            if let report = model.report {
                share(report)
                Section {
                    Text(verbatim: report.text)
                        .font(Typography.consoleLine)
                        .textSelection(.enabled)
                } header: {
                    Text(.reachy("What the report says"))
                }
            }
        }
        .formStyle(.grouped)
        .readablePage()
    }

    private var results: some View {
        Section {
            ForEach(RobotCheckPlan.Part.allCases, id: \.self) { part in
                RobotCheckResultRow(part: part, result: plan.result(part))
            }
        } footer: {
            Text(
                .reachy(
                    // swiftlint:disable:next line_length
                    "A pass means that the robot did what this check asked. It does not prove that a part has no fault."
                )
            )
        }
    }

    private func share(_ report: RobotCheckReport) -> some View {
        Section {
            ShareLink(
                item: RobotCheckReportExport(report: report),
                preview: SharePreview(.reachy("Robot check report"))
            ) {
                Label(.reachy("Share the report"), systemImage: "square.and.arrow.up")
            }
            Button(.reachy("Copy"), systemImage: "doc.on.doc") {
                Clipboard.copy(report.text)
            }
            Link(destination: SupportLinks.supportPage) {
                Label(.reachy("Support page"), systemImage: "questionmark.circle")
            }
        } footer: {
            Text(
                .reachy(
                    // swiftlint:disable:next line_length
                    "The app sends nothing by itself. The report leaves out the robot's name, its addresses, its serial number and your account."
                )
            )
        }
    }
}

struct RobotCheckResultRow: View {
    let part: RobotCheckPlan.Part
    let result: RobotCheckPlan.Result

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack {
                    Text(RobotCheckCaption.title(for: part))
                    Spacer()
                    Text(RobotCheckCaption.text(for: result.verdict))
                        .foregroundStyle(RobotCheckCaption.tone(for: result.verdict).style)
                }
                Text(RobotCheckCaption.text(for: result.reason))
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: RobotCheckCaption.systemImage(for: result.verdict))
                .foregroundStyle(RobotCheckCaption.tone(for: result.verdict).style)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The report as a file, in the shape of `IncidentJournalExport`.
struct RobotCheckReportExport: Transferable, Sendable {
    let report: RobotCheckReport

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { Data($0.report.text.utf8) }
            .suggestedFileName { $0.report.filename }
    }
}

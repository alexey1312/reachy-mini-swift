import ReachyDesign
import ReachyKit
import SwiftUI

/// Updates the robot's software over Bluetooth, right after it joined a network.
///
/// The status row is `SystemUpdateCaption`'s, the one that Settings and the update gate
/// draw, so the three surfaces say the same thing about the same state. What is this
/// step's own is the explanation above it and the installer's last line under it.
struct OnboardingUpdateStep: View {
    let model: OnboardingModel
    let update: OnboardingUpdateModel

    var body: some View {
        OnboardingStepScaffold(title: title, message: message) {
            // The version the check read. Once the update finished it is the old one.
            if update.isRequired, let installed = update.installed, !isFinished {
                Section {
                    LabeledContent(.reachy("Robot runs"), value: installed)
                    LabeledContent(.reachy("This app needs"), value: DaemonCompatibilityPolicy.minimumVersion)
                }
            }
            Section {
                SystemUpdateStatusRow(row: SystemUpdateCaption.row(
                    for: update.state,
                    purpose: update.purpose,
                    installed: update.installed
                ))
                if update.state == .installing, let line = update.lastLine {
                    Text(verbatim: line)
                        .font(Typography.consoleLine)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            } footer: {
                if case .available = update.state {
                    Text(
                        .reachy(
                            // swiftlint:disable:next line_length
                            "The robot downloads the update itself, so it needs internet access. It restarts when the update finishes."
                        )
                    )
                }
            }
        } actions: {
            actions
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch update.state {
        case .available:
            ReachyActionButton(.reachy("Update now"), fullWidth: true) {
                Task { await update.install() }
            }
        case .finished:
            ReachyActionButton(.reachy("Continue"), fullWidth: true) {
                model.continueToHandoff()
            }
        case .failed, .robotOffline, .upToDate:
            ReachyActionButton(.reachy("Try again"), fullWidth: true) {
                Task { await model.checkForUpdate() }
            }
        case .idle, .checking, .installing, .restarting:
            EmptyView()
        }
        if update.canSkip {
            ReachyActionButton(.reachy("Skip"), emphasis: .quiet, fullWidth: true) {
                model.continueToHandoff()
            }
        }
    }

    private var isFinished: Bool {
        if case .finished = update.state {
            return true
        }
        return false
    }

    private var title: String {
        if isFinished {
            return String(localized: .reachy("Update finished"))
        }
        return update.isRequired
            ? String(localized: .reachy("This robot needs a software update"))
            : String(localized: .reachy("Robot update"))
    }

    private var message: String {
        switch update.state {
        case .idle, .checking:
            String(localized: .reachy("The robot is on the network now, so it can look for a newer release."))
        case .available:
            availableMessage
        case .installing, .restarting:
            String(
                localized: .reachy(
                    // swiftlint:disable:next line_length
                    "The robot downloads the update over its network and restarts when it is done. Keep this screen open until then."
                )
            )
        case .finished:
            String(localized: .reachy("The robot answered on the network with its new release."))
        case .upToDate, .robotOffline, .failed:
            stoppedMessage
        }
    }

    private var availableMessage: String {
        if update.isRequired {
            return String(localized: .reachy("This app cannot use the robot until it runs a newer release."))
        }
        return String(localized: .reachy("A newer release is ready. You can install it now, or later in Settings."))
    }

    /// The update cannot run, or it did not finish.
    private var stoppedMessage: String {
        if update.isRequired {
            return String(
                localized: .reachy(
                    // swiftlint:disable:next line_length
                    "You can try again, or finish setup now. The app asks for the update again when it connects to the robot."
                )
            )
        }
        return String(localized: .reachy("You can try again, or skip the update and install it later in Settings."))
    }
}

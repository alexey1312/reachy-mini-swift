import ReachyDesign
import ReachyKit
import SwiftUI

/// Robot software updates from settings, as opposed to the blocking
/// `DaemonUpdateScreen` a too-old daemon lands on. Same model, same log.
struct SystemUpdateCard: View {
    let session: RobotSession

    /// The screen that shows the card owns the model, and a preview injects one.
    /// `nil` until that screen builds it.
    let model: SystemUpdateModel?
    @AppStorage("update.preRelease") private var preRelease = false
    @State private var showsLog = false

    @MainActor
    init(session: RobotSession, model: SystemUpdateModel?) {
        self.session = session
        self.model = model
    }

    var body: some View {
        Section {
            statusRow
            PreReleaseToggle(session: session, model: model, preRelease: $preRelease)
            actions
        } header: {
            Text(.reachy("System update"))
        } footer: {
            // One view, not two: given a bare pair of `Text`s the section footer
            // rendered only the first, and the warning vanished with no error
            // anywhere.
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(.reachy("The robot downloads updates itself and restarts when one finishes."))
                PreReleaseToggle.RefusalNote(session: session)
            }
        }
        .sheet(isPresented: $showsLog) {
            if let model {
                NavigationStack {
                    LogConsoleView(
                        model: model.log,
                        source: session.address?.displayString ?? "robot",
                        emptyDescription: String(localized: .reachy("The robot has not sent any installer output yet."))
                    )
                    .navigationTitle(.reachy("Update log"))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            ReachySheetDismissButton { showsLog = false }
                        }
                    }
                }
                .reachySheet()
            }
        }
    }

    private var statusRow: some View {
        SystemUpdateStatusRow(
            row: SystemUpdateCaption.row(
                for: model?.state ?? .idle,
                purpose: .offered,
                installed: session.lastStatus?.version
            )
        )
    }

    @ViewBuilder
    private var actions: some View {
        if case .available = model?.state {
            Button(.reachy("Update now")) {
                Task { await model?.install(preRelease: preRelease) }
            }
        } else if !(model?.isBusy ?? true) {
            Button(.reachy("Check for updates")) {
                Task { await model?.check(preRelease: preRelease) }
            }
        }
        if model?.log.entries.isEmpty == false {
            Button(.reachy("Show installer log")) { showsLog = true }
        }
    }
}

import ReachyDesign
import ReachyKit
import SwiftUI

/// The robots central listed before and does not list now.
///
/// A row is greyed out and opens nothing, because there is no robot at the other
/// end to connect to. Its one action is Forget, as a swipe and in the context menu.
/// Forget asks nothing first: the row comes back by itself when central lists the
/// robot again, so a mistaken tap costs nothing.
///
/// The footer says what to check. "Offline" alone gives the reader nothing to do.
struct OfflineRobotsSection: View {
    let model: YourReachiesModel
    let records: [RelayRobotRecord]

    var body: some View {
        Section {
            ForEach(records) { record in
                RelayRobotRowLayout(
                    // A robot that never sent a name is still one robot, and its
                    // hardware id is the one thing that says which.
                    title: record.name ?? record.hardwareID,
                    subtitle: model.offlineCaption(for: record),
                    isDimmed: true
                )
                .swipeActions { forgetButton(record) }
                // The same action where there is no swipe: a pointer on macOS, or
                // VoiceOver anywhere.
                .contextMenu { forgetButton(record) }
            }
        } header: {
            Text(.reachy("Offline"))
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(.reachy("Check that the robot is powered on and joined to a Wi-Fi network with internet access."))
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "A robot that cannot join its Wi-Fi puts up its own reachy-mini-ap network. Set it up again over Bluetooth from the Connect screen."
                    )
                )
                Text(.reachy("A robot linked to another Hugging Face account does not come back here. Forget it."))
            }
        }
    }

    private func forgetButton(_ record: RelayRobotRecord) -> some View {
        Button(.reachy("Forget"), role: .destructive) {
            model.forget(record)
        }
    }
}

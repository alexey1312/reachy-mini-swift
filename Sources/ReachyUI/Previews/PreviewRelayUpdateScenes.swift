import ReachyKit
@testable import ReachyUI
import SwiftUI

/// The robot's update over the relay, on the settings screen and on the update gate.
///
/// A file of its own because `PreviewSettingsScenes.swift` sits at SwiftLint's
/// 300-line body limit. The session is a relayed Wireless: `wireless_version: false` in
/// its status, as the relay reports it, and a client that central lists as `wifi`.
@MainActor
extension PreviewScene {
    static func relayUpdateSession(version: String) -> RobotSession {
        .preview(
            phase: .connected(RobotIdentity(hardwareID: "hw-preview", name: "Reachy Mini", daemonVersion: version)),
            status: .preview(wirelessVersion: false, version: version),
            address: nil,
            link: .remote,
            client: PreviewRelayUpdateClient(status: .preview(wirelessVersion: false, version: version))
        )
    }

    static func relaySettings(version: String) -> some View {
        settings(relayUpdateSession(version: version))
    }

    static func relayDaemonUpdate(
        _ requirement: DaemonUpdateRequirement,
        state: SystemUpdateModel.State = .idle
    ) -> some View {
        let session = relayUpdateSession(version: requirement.reported)
        return NavigationHost {
            DaemonUpdateScreen(
                session: session,
                requirement: requirement,
                model: .preview(state: state, session: session)
            )
        }
        .preview()
    }
}

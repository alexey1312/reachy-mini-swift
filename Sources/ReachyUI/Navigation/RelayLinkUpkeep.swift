import Combine
import ReachyDesign
import ReachyMedia
import SwiftUI
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// What the root owes a relay session when the app leaves the foreground, comes back,
/// and ends.
///
/// - **Back from the background, a stream that streamed when the app left is checked.**
///   While the app was away the path can have gone, and the peer connection says so only
///   once ICE consent fails, about 30 s later — a frozen picture that reads as live. So
///   the link asks the robot one `get_version` and dials again when it stays silent
///   (`RemoteRobotLink.confirmLink()`). Only `.background` counts as away: `.inactive` is a
///   pulled-down Control Centre or a system prompt, and the app kept running through it.
/// - **At termination the link hangs up with `client_stop`**, within a short bound
///   (`RemoteRobotLink.hangUpBeforeTermination()`), so the robot does not hold the session
///   as busy for the next launch.
///
/// The LAN has no part in this: the root holds a `RemoteRobotLink` only over the relay,
/// and on the LAN the socket closing with the process ends the session there anyway.
///
/// The two effects are closures with defaults, so a test drives the decisions with no
/// peer connection and no relay.
@MainActor
final class RelayLinkUpkeep {
    typealias Confirm = @MainActor (RemoteRobotLink) async -> Void
    typealias HangUp = @MainActor (RemoteRobotLink) -> Void

    private let confirm: Confirm
    private let hangUp: HangUp
    /// The link that streamed when the app went to the background. Weak, because a link
    /// that the root let go of meanwhile is not one to check.
    private weak var leftStreaming: RemoteRobotLink?

    init(
        confirm: @escaping Confirm = { await $0.confirmLink() },
        hangUp: @escaping HangUp = { $0.hangUpBeforeTermination() }
    ) {
        self.confirm = confirm
        self.hangUp = hangUp
    }

    func sceneChanged(to phase: ScenePhase, link: RemoteRobotLink?) async {
        switch phase {
        case .background:
            leftStreaming = link?.camera.phase == .streaming ? link : nil
        case .active:
            let left = leftStreaming
            leftStreaming = nil
            // The same link, still streaming. A session that already noticed is healing
            // itself, and a different link was dialled after the app came back.
            guard let link, link === left, link.camera.phase == .streaming else { return }
            await confirm(link)
        default:
            break
        }
    }

    func appWillTerminate(link: RemoteRobotLink?) {
        guard let link else { return }
        hangUp(link)
    }

    static var willTerminate: Notification.Name {
        #if os(macOS)
            NSApplication.willTerminateNotification
        #else
            UIApplication.willTerminateNotification
        #endif
    }
}

/// Runs `RelayLinkUpkeep` off the scene phase the root's lifecycle already reads for the
/// viewport, and off the app's termination.
///
/// A modifier of its own rather than more lines in `RootLifecycle`, whose body has no
/// cyclomatic budget left and whose file is near SwiftLint's length limit. A task of its
/// own as well, so that a check that waits out the reply budget holds up neither the
/// move refresh nor the notification centre there.
///
/// **Nothing under `reachyPreviewMode`**: a preview of a relay root holds a link, and a
/// capture must neither ask a robot nor hang up on one.
struct RootRelayUpkeep: ViewModifier {
    let remoteLink: RemoteRobotLink?

    @State private var upkeep = RelayLinkUpkeep()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.reachyPreviewMode) private var previewMode

    func body(content: Content) -> some View {
        content
            .task(id: scenePhase) {
                await sceneChanged()
            }
            .onReceive(NotificationCenter.default.publisher(for: RelayLinkUpkeep.willTerminate)) { _ in
                appWillTerminate()
            }
    }

    private func sceneChanged() async {
        guard !previewMode else { return }
        await upkeep.sceneChanged(to: scenePhase, link: remoteLink)
    }

    private func appWillTerminate() {
        guard !previewMode else { return }
        upkeep.appWillTerminate(link: remoteLink)
    }
}

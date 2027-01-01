import HuggingFaceAuth
import ReachyDesign
import ReachyKit
import ReachyMedia
import SwiftUI

/// Presents the robot check, and holds its model.
///
/// **Above the gate and the shell, as `RootSheets` is.** A link that drops in the middle
/// throws the shell away, and the check must then still say what it found.
///
/// The model is built when the router asks, and never in the sheet's content closure, which
/// runs again at each update (`RootSheets` gives the reason).
struct RootRobotCheck: ViewModifier {
    let session: RobotSession
    let router: ReachyRouter
    let hfAccount: HFAccount
    let remoteLink: RemoteRobotLink?

    @State private var model: RobotCheckModel?

    func body(content: Content) -> some View {
        content
            .onChange(of: router.showsRobotCheck) { _, shows in
                guard shows, model == nil else { return }
                model = makeModel()
            }
            .sheet(item: $model, onDismiss: dismissed) { model in
                RobotCheckFlow(model: model) { self.model = nil }
                    .reachySheet()
            }
    }

    private func dismissed() {
        router.showsRobotCheck = false
    }

    private func makeModel() -> RobotCheckModel {
        RobotCheckModel(
            session: session,
            readPose: RobotSenses.source(for: session, connection: remoteLink?.client)?.readPose,
            makeCamera: makeCamera,
            context: .init(accountName: hfAccount.username, journal: .shared)
        )
    }

    /// Over the relay, the camera that is already up. On the LAN, one of the check's own.
    ///
    /// The viewport's LAN camera is not borrowed: it stops, and is replaced, each time the
    /// app leaves the front, and the step would keep a dead one. The robot serves several
    /// viewers. Muted, so a viewport that also streams does not play the robot twice.
    private func makeCamera() -> RobotCheckModel.Camera? {
        if let camera = remoteLink?.camera {
            return .init(session: camera, isOwned: false)
        }
        guard case let .lan(address) = session.link, let camera = try? CameraSession(address: address) else {
            return nil
        }
        camera.setRobotAudioMuted(true)
        return .init(session: camera, isOwned: true)
    }
}

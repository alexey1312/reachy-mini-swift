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
    let viewport: ViewportModel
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

    /// The camera that is already up, where there is one. On the LAN with the 3D model on
    /// screen there is none, and the check dials its own.
    private func makeCamera() -> RobotCheckModel.Camera? {
        if let camera = remoteLink?.camera ?? viewport.cameraSession {
            return .init(session: camera, isOwned: false)
        }
        guard case let .lan(address) = session.link, let camera = try? CameraSession(address: address) else {
            return nil
        }
        return .init(session: camera, isOwned: true)
    }
}

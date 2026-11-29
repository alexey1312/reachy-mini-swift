import ReachyDesign
import ReachyKit
import ReachyMedia
import SwiftUI

/// Feeds the connection journal from the root, where both phases are in view.
///
/// A modifier of its own rather than two more lines in `RootLifecycle`, whose body
/// has no cyclomatic budget left. It decides nothing: `SessionIncidentFeed` and
/// `CameraIncidentFeed` decide, and this hands their reports to the journal.
///
/// **The camera is the relay link's when there is one, and the viewport's
/// otherwise.** Over the relay the viewport borrows the link's camera only while the
/// camera is on screen, so the link is the one to watch: that peer connection is the
/// session, and it can stall while the reader is on another tab. On the LAN the
/// viewport owns its camera and drops it when it goes off screen, which reads as the
/// camera going away and records nothing.
///
/// **Nothing under `reachyPreviewMode`**, so a snapshot run and the storybook
/// record nothing into the shared journal.
struct RootIncidentFeed: ViewModifier {
    let session: RobotSession
    let viewport: ViewportModel
    let remoteLink: RemoteRobotLink?
    let journal: ConnectionJournal

    @State private var cameraFeed = CameraIncidentFeed()
    @Environment(\.reachyPreviewMode) private var previewMode

    func body(content: Content) -> some View {
        content
            .onChange(of: session.phase) { old, new in
                guard !previewMode, let report = SessionIncidentFeed.report(from: old, to: new) else { return }
                journal.record(report)
            }
            .onChange(of: camera) { old, new in
                guard !previewMode, let report = cameraFeed.report(from: old, to: new) else { return }
                journal.record(report)
            }
    }

    private var camera: CameraIncidentFeed.Observation {
        CameraIncidentFeed.Observation(remoteLink?.camera ?? viewport.cameraSession)
    }
}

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
/// **The camera is the link's when there is one, and the viewport's otherwise.**
/// `link` is the relay link, or on the LAN the first run's link while the first run
/// shows its camera step. Over the relay the viewport borrows the link's camera only
/// while the camera is on screen, so the link is the one to watch: that peer
/// connection is the session, and it can stall while the reader is on another tab.
/// On the LAN the viewport owns its camera and drops it when it goes off screen,
/// which reads as the camera going away and records nothing.
///
/// **Each connect writes a note with the kind of link and the daemon version**
/// (`SessionIncidentFeed.connectNote`), because the export's header names only the
/// session at the time of the export.
///
/// **Nothing under `reachyPreviewMode`**, so a snapshot run and the storybook
/// record nothing into the shared journal.
struct RootIncidentFeed: ViewModifier {
    let session: RobotSession
    let viewport: ViewportModel
    let link: RemoteRobotLink?
    let journal: ConnectionJournal

    @State private var cameraFeed = CameraIncidentFeed()
    @Environment(\.reachyPreviewMode) private var previewMode

    func body(content: Content) -> some View {
        content
            .onChange(of: session.phase) { old, new in
                guard !previewMode else { return }
                if let note = SessionIncidentFeed.connectNote(
                    from: old,
                    to: new,
                    link: IncidentJournalExport.linkName(for: session.link)
                ) {
                    journal.record(note)
                }
                if let report = SessionIncidentFeed.report(from: old, to: new) {
                    journal.record(report)
                }
            }
            .onChange(of: camera) { old, new in
                guard !previewMode, let report = cameraFeed.report(from: old, to: new) else { return }
                journal.record(report)
            }
    }

    private var camera: CameraIncidentFeed.Observation {
        CameraIncidentFeed.Observation(link?.camera ?? viewport.cameraSession)
    }
}

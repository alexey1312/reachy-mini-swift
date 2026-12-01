import Foundation
import ReachyDesign
import ReachyKit

/// An incident's kind in words, and the symbol beside them.
///
/// Here rather than in `ReachyKit`, for the reason `DaemonStateCaption` gives: the
/// catalogue lives in `ReachyDesign`, which `ReachyKit` does not link. The export
/// prints the kind's raw value instead, so a bug report reads the same in every
/// language.
enum ConnectionIncidentCaption {
    static func title(for kind: ConnectionIncident.Kind) -> LocalizedStringResource {
        switch kind {
        case .linkDegraded: .reachy("Robot unreachable")
        case .linkRecovered: .reachy("Robot reachable again")
        case .cameraRedial: .reachy("Camera reconnecting")
        case .cameraRecovered: .reachy("Camera reconnected")
        case .cameraStalled: .reachy("Camera stopped trying")
        case .sessionEnded: .reachy("Session ended")
        case .mediaDidNotStart: .reachy("Camera did not start")
        case .note: .reachy("Note")
        }
    }

    static func systemImage(for kind: ConnectionIncident.Kind) -> String {
        switch kind {
        case .linkDegraded: "wifi.exclamationmark"
        case .linkRecovered: "wifi"
        case .cameraRedial: "arrow.triangle.2.circlepath"
        case .cameraRecovered: "video"
        case .cameraStalled, .mediaDidNotStart: "video.slash"
        case .sessionEnded: "xmark.circle"
        case .note: "note.text"
        }
    }
}

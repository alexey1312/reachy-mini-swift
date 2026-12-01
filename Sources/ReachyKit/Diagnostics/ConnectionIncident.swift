import Foundation

/// One thing that happened to the connection, as the journal keeps it.
///
/// The words for a kind are the screen's to choose (`ConnectionIncidentCaption`):
/// `ReachyKit` links no string catalogue. The raw value is the stable name that an
/// exported journal prints, so a bug report reads the same in every language.
public struct ConnectionIncident: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        /// The session became unreachable: a poll failed, or the network path went away.
        case linkDegraded = "link-degraded"
        /// An unreachable session answered its polls again.
        case linkRecovered = "link-recovered"
        /// The camera stream dropped after it flowed, and the camera dials again.
        case cameraRedial = "camera-redial"
        /// The camera streams again after a drop, a stall or a failure.
        case cameraRecovered = "camera-recovered"
        /// Two attempts in a row did not connect, so the camera stopped trying for now.
        case cameraStalled = "camera-stalled"
        /// The camera's session ended, and nothing tries it again: the robot or central
        /// ended it, or it failed on this device. The robot's own session can still be
        /// connected. The detail carries the reason.
        case sessionEnded = "session-ended"
        /// The robot said that its media pipeline did not start.
        case mediaDidNotStart = "media-did-not-start"
        /// Free text from code that knows more than a phase change can tell.
        case note
    }

    /// What a feed hands the journal. The journal adds the time and the identifier.
    public struct Report: Equatable, Sendable {
        public let kind: Kind
        public let detail: String?

        public init(_ kind: Kind, detail: String? = nil) {
            self.kind = kind
            self.detail = detail
        }
    }

    /// The order of recording. Two incidents can carry the same time, so the time is
    /// not an identifier.
    public let id: Int
    public let kind: Kind
    public let date: Date
    /// Scrubbed, on one line, and at most `ConnectionJournal.detailLimit` characters.
    public let detail: String?
}

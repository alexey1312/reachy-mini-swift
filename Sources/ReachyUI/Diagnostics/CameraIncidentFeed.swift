import Foundation
import ReachyKit
import ReachyMedia

/// Turns a change of the camera's phase into an incident, or into nothing.
///
/// Here rather than beside `SessionIncidentFeed`, because `ReachyKit` does not
/// link `ReachyMedia` and `CameraSession.Phase` lives there.
///
/// **A value with one flag, not a bare function of two phases.** `.connecting →
/// .streaming` is a first connect or a recovery, and only what came before tells the
/// two apart: a stream that dropped and dials again passes through `.connecting` on
/// its way back. So the feed remembers whether the stream was lost since it last flowed.
struct CameraIncidentFeed {
    /// One reading of the camera the root observes: which session, and its phase.
    /// `nil` for both while there is no camera.
    struct Observation: Equatable {
        let camera: ObjectIdentifier?
        let phase: CameraSession.Phase?

        @MainActor
        init(_ session: CameraSession?) {
            camera = session.map(ObjectIdentifier.init)
            phase = session?.phase
        }

        init(camera: ObjectIdentifier?, phase: CameraSession.Phase?) {
            self.camera = camera
            self.phase = phase
        }
    }

    /// The stream dropped, stalled or failed since it last flowed.
    private(set) var isInterrupted = false
    /// The camera was `.stalled` since it last flowed. A probe that stalls too is the
    /// same outage and records nothing new; without this, a relay stall would write one
    /// incident per probe and a long LAN outage one a minute, past the journal's fifty.
    private(set) var hasStalled = false

    /// The same as the phase form, for a change that may be a different camera.
    ///
    /// A new camera starts from nothing: the old one goes away, which forgets the
    /// interruption, and the new one is read from no phase at all. Without that, a
    /// relay session replaced by the next one would report its first stream as a
    /// recovery, and a stream of one camera into the stall of the next as a redial.
    mutating func report(from old: Observation, to new: Observation) -> ConnectionIncident.Report? {
        guard old.camera == new.camera else {
            _ = report(from: old.phase, to: nil)
            return report(from: nil, to: new.phase)
        }
        return report(from: old.phase, to: new.phase)
    }

    /// `nil` stands for no camera. A camera that goes away — stopped, detached, or
    /// the viewport on another tab — reports nothing and forgets the interruption.
    mutating func report(
        from old: CameraSession.Phase?,
        to new: CameraSession.Phase?
    ) -> ConnectionIncident.Report? {
        guard old != new else { return nil }
        guard let new else {
            isInterrupted = false
            hasStalled = false
            return nil
        }
        switch new {
        case .streaming:
            defer {
                isInterrupted = false
                hasStalled = false
            }
            return isInterrupted ? ConnectionIncident.Report(.cameraRecovered) : nil
        case .connecting, .waitingForProducer:
            // From anything but a stream this is a step inside an attempt, or a
            // retry somebody asked for.
            guard old == .streaming else { return nil }
            isInterrupted = true
            return ConnectionIncident.Report(.cameraRedial)
        case .stalled:
            isInterrupted = true
            guard !hasStalled else { return nil }
            hasStalled = true
            return ConnectionIncident.Report(.cameraStalled)
        case .mediaDidNotStart:
            isInterrupted = true
            return ConnectionIncident.Report(.mediaDidNotStart)
        case let .failed(reason):
            isInterrupted = true
            return ConnectionIncident.Report(.sessionEnded, detail: reason)
        }
    }
}

import Foundation

/// Whether the robot still answers over the data channel.
///
/// The camera asks this when the app comes back to the foreground over the relay.
/// A peer connection that died while the app was away can still read as connected:
/// libwebrtc notices a dead path only when ICE consent fails, about 30 s later, and
/// the status poll swallows a silent `get_state`. One `get_version` says more, sooner.
public extension RemoteRobotConnection {
    /// Sends `get_version` past the cached identity and waits the reply budget.
    ///
    /// True when the robot answers, also with an error, because an answer is a live link.
    /// False when it stays silent for the whole budget. Nil when the ask says nothing about
    /// the link: the channel closed, the ask was cancelled, or a send failed.
    ///
    /// Ask only while the data channel is open. On a channel that is not open, the
    /// command waits the opening budget, which times a negotiation and not the robot.
    func answersOverDataChannel() async -> Bool? {
        do {
            try await control.perform("get_version", correlation: .replyKey("version"))
            return true
        } catch RemoteControlChannel.Failure.timedOut {
            return false
        } catch RemoteControlChannel.Failure.robot(_) {
            return true
        } catch {
            return nil
        }
    }
}

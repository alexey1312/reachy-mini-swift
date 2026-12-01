import Foundation
@testable import ReachyKit
import Testing

/// Central refuses and evicts with short reason codes. They are the only
/// explanation a remote user gets, and they mean genuinely different things.
@Suite("Remote session endings")
struct RemoteSessionEndTests {
    @Test("a busy robot names what is running on it")
    func namesTheActiveApp() {
        let end = RemoteSessionEnd(reason: "robot_busy", activeApp: "Hand Tracker")

        #expect(end.message.contains("Hand Tracker"))
        #expect(end.isWorthRetrying)
    }

    @Test("a busy robot with nothing named still says it is busy")
    func handlesAMissingAppName() {
        #expect(RemoteSessionEnd(reason: "robot_busy").message.localizedCaseInsensitiveContains("in use"))
    }

    /// Someone walked up to the robot and started an app on it. Retrying would
    /// take it away from them.
    @Test("a local app taking over is explained as that, and not worth retrying")
    func explainsLocalTakeover() {
        let end = RemoteSessionEnd(reason: "local_app_started")

        #expect(end.message.localizedCaseInsensitiveContains("app"))
        #expect(end.isWorthRetrying == false)
    }

    /// The same account opened the robot somewhere else. Retrying here would
    /// bounce the other device, and then it would bounce this one back.
    @Test("another device taking over is not worth retrying either")
    func explainsDeviceTakeover() {
        let end = RemoteSessionEnd(reason: "install_id_takeover")

        #expect(end.message.localizedCaseInsensitiveContains("another device"))
        #expect(end.isWorthRetrying == false)
    }

    /// Daemon 1.13.0 hands a quiet session's robot to the next one that asks.
    /// Retrying would take it back from whoever asked.
    @Test("a session taken over by a newer one is explained, and not worth retrying")
    func explainsSupersession() {
        let end = RemoteSessionEnd(reason: "superseded")

        #expect(end.message.localizedCaseInsensitiveContains("took over"))
        #expect(end.isWorthRetrying == false)
    }

    /// A daemon that is stopping will not answer a retry sent at once, but it comes back:
    /// the camera waits for it and probes, rather than show an ending.
    @Test("a robot shutting down says so, is not retried at once, and is waited for")
    func explainsAStoppingRobot() {
        let end = RemoteSessionEnd(reason: "robot_stopping")

        #expect(end.message.localizedCaseInsensitiveContains("shutting down"))
        #expect(end.isWorthRetrying == false)
        #expect(end.isNegotiationStall == false)
        #expect(end.isRobotStopping)
    }

    /// Only the daemon stopping comes back on its own. A robot somebody took does not,
    /// and waiting for it to is how two devices fight over it.
    @Test("nothing but a stopping daemon is waited for")
    func onlyAStoppingDaemonIsWaitedFor() {
        let others = [
            "robot_busy", "robot_busy_local", "local_app_started", "install_id_takeover", "superseded",
            "ice_negotiation_timeout", "peer_connection_failed", "gremlins",
        ]
        for reason in others {
            #expect(RemoteSessionEnd(reason: reason).isRobotStopping == false, "\(reason)")
        }
    }

    /// The robot's negotiation watchdog ending a session is a stall, not a refusal:
    /// the camera spends its one retry on it rather than showing the code. Nothing a
    /// person did is one, or a robot somebody took would be retried out from under them.
    @Test("the robot's own negotiation watchdog is a stall; a refusal is not")
    func recognisesANegotiationStall() {
        #expect(RemoteSessionEnd(reason: "ice_negotiation_timeout").isNegotiationStall)
        #expect(RemoteSessionEnd(reason: "peer_connection_failed").isNegotiationStall)
        for refusal in ["robot_busy", "local_app_started", "install_id_takeover", "gremlins"] {
            #expect(RemoteSessionEnd(reason: refusal).isNegotiationStall == false, "\(refusal)")
        }
    }

    /// A reason a later central invents must still produce a sentence, and must
    /// carry the raw code so a bug report can name it.
    @Test("an unfamiliar reason is still shown, verbatim")
    func carriesAnUnknownReason() {
        #expect(RemoteSessionEnd(reason: "gremlins").message.contains("gremlins"))
    }
}

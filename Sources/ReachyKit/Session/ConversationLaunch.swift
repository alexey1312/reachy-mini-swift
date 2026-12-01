import Foundation

/// What a one-tap "Talk" does next, decided from what the robot said.
///
/// Pure and in ReachyKit, so the Robot tab, a later Shortcut and `swift test` share one
/// set of rules. The steps run in this order, which is the order Pollen's mobile app
/// uses, read as a specification:
///
/// 1. The conversation app already holds the robot: attach to it.
/// 2. Another app holds the robot: refuse, and name it. Taking the robot from an app
///    somebody started is not a tap's decision.
/// 3. Clear an app in the `error` state. The daemon accepts a new start after `done`.
/// 4. The conversation app is not installed: install it, then start it.
/// 5. Start it.
public enum ConversationLaunch {
    /// The conversation app's entry point, the name `start-app` and `apps.start` take.
    public static let appName = "reachy_mini_conversation_app"

    public enum Plan: Equatable, Sendable {
        /// The conversation app holds the robot already.
        case attach(RobotApp)
        /// Another app holds the robot.
        case refuse(busyWith: RobotApp)
        /// An app that ended still holds the slot. Stop it, then plan again.
        case clearEndedApp
        /// The conversation app is not on the robot.
        case install
        case start
    }

    /// - Parameters:
    ///   - running: the reading of the robot's app slot.
    ///   - isInstalled: whether the robot lists the conversation app, or nil when this
    ///     link cannot list what is installed (the relay before daemon 1.13). Nil
    ///     starts first: the daemon's own refusal then says whether to install.
    public static func plan(running: RobotAppStatus?, isInstalled: Bool?) -> Plan {
        if let running, running.state != .done {
            if running.app.exposesConversationRPC, running.state == .running || running.state == .starting {
                return .attach(running.app)
            }
            if running.state.isBusy {
                return .refuse(busyWith: running.app)
            }
            return .clearEndedApp
        }
        if isInstalled == false {
            return .install
        }
        return .start
    }

    /// The catalogue card to install: Pollen's own Space first, because a fork carries
    /// the same entry point and the robot would start whichever it has.
    public static func catalogueEntry(in catalogue: [RobotApp]) -> RobotApp? {
        let candidates = catalogue.filter(\.exposesConversationRPC)
        return candidates.first { $0.spaceID == "pollen-robotics/\(appName)" } ?? candidates.first
    }

    /// Whether a refused start means that the app is not on the robot.
    ///
    /// Only the relay before daemon 1.13 gets here, because it cannot list what is
    /// installed. The daemon's sentence is the only signal, so it is matched loosely.
    public static func startRefusalMeansNotInstalled(_ message: String) -> Bool {
        let lowered = message.lowercased()
        return lowered.contains("not installed") || lowered.contains("not found") || lowered.contains("no such app")
            || lowered.contains("no entry point found for app '\(appName)'")
    }
}

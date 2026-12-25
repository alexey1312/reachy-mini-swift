import Foundation
import ReachyDesign
import ReachyKit

/// What the robot does now, as a pose of `ReachyFace`.
///
/// **The first matching row wins, and a state nobody reported is `neutral`.** The face is
/// read faster than any caption beside it, so a guess here is the loudest wrong thing on
/// the screen.
enum ReachyFaceState {
    /// The conditions the pose depends on, apart from the session that reports them.
    /// The defaults are a robot that is awake with nothing to do.
    struct Situation {
        var isUnreachable = false
        var hasFault = false
        var hasStatus = true
        /// Set on the tap, before the robot answers. So `waking` and `settling` say only
        /// that the app waits, and the head rises when the status says so.
        var powerTransition: RobotSession.PowerTransition?
        var isBackendRunning = true
        var motorMode: Components.Schemas.MotorControlMode? = .enabled
        var conversation = Conversation.none
        var isMoving = false
        /// Another app or a teleop surface has the robot, and only it knows what it does.
        var isHeld = false
    }

    enum Conversation: Equatable {
        case none
        /// The turn is nil until the app reports one (`ConversationModel.turn`).
        case live(ConversationTurn?)
    }

    static func pose(in situation: Situation) -> ReachyFacePose {
        if situation.isUnreachable || situation.hasFault { return .lost }
        guard situation.hasStatus else { return .neutral }
        if let transition = situation.powerTransition { return pose(for: transition) }
        guard situation.isBackendRunning, situation.motorMode != .disabled else { return .asleep }
        // Gravity compensation, where a hand moves the robot, or a mode it did not name.
        guard situation.motorMode == .enabled else { return .neutral }
        if case let .live(turn) = situation.conversation { return pose(for: turn) }
        if situation.isMoving { return .moving }
        return situation.isHeld ? .neutral : .ready
    }

    private static func pose(for transition: RobotSession.PowerTransition) -> ReachyFacePose {
        switch transition {
        case .startingBackend, .wakingUp: .waking
        case .goingToSleep, .stoppingBackend: .settling
        }
    }

    private static func pose(for turn: ConversationTurn?) -> ReachyFacePose {
        switch turn {
        case .listening: .listening
        case .thinking: .thinking
        case .speaking: .speaking
        case .ready: .ready
        case .unknown, nil: .neutral
        }
    }

    /// The last sound of each speaker.
    ///
    /// Two slots and not one. The app sends the microphone's level while Reachy speaks
    /// too, so in one slot the two take turns, and the quiet one pulls the face down.
    struct Voices: Equatable {
        private var user: ReachyFaceSound?
        private var assistant: ReachyFaceSound?

        mutating func hear(_ level: ConversationLevel, at date: Date) {
            let sound = ReachyFaceSound(level: level.rms, at: date)
            switch level.role {
            case .user: user = sound
            case .assistant: assistant = sound
            case .unknown: break
            }
        }

        /// The sound that moves this pose: the user's while Reachy listens, and Reachy's
        /// own while it speaks.
        func sound(for pose: ReachyFacePose) -> ReachyFaceSound? {
            switch pose {
            case .listening: user
            case .speaking: assistant
            default: nil
            }
        }
    }
}

@MainActor
extension ReachyFaceState {
    static func pose(session: RobotSession, conversation: ConversationModel?) -> ReachyFacePose {
        var situation = Situation(
            hasFault: session.backendFault != nil,
            hasStatus: session.lastStatus != nil,
            powerTransition: session.powerTransition,
            isBackendRunning: session.isBackendRunning,
            motorMode: session.motorMode,
            isMoving: session.currentMove != nil,
            isHeld: session.runningApp?.isBusy == true || session.isTeleoperated
        )
        if case .unreachable = session.phase {
            situation.isUnreachable = true
        }
        if let conversation, conversation.isLive {
            situation.conversation = .live(conversation.turn)
        }
        return pose(in: situation)
    }

    /// The pose at the end of the first run. The reader may skip the step that wakes the
    /// robot, and then there is nothing to jump for.
    static func firstRunEndPose(session: RobotSession) -> ReachyFacePose {
        session.isAwake ? .happy : .neutral
    }

    /// The pose on the conversation screen, which is about the conversation and nothing
    /// else: with none to follow, the face claims nothing. A robot out of reach is the
    /// exception, because the feed closes some seconds later and that is no recovery.
    static func conversationPose(session: RobotSession, model: ConversationModel) -> ReachyFacePose {
        if case .unreachable = session.phase { return .lost }
        return model.isLive ? pose(session: session, conversation: model) : .neutral
    }
}

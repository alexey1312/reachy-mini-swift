import Foundation
import ReachyDesign
import ReachyKit
@testable import ReachyUI
import Testing

/// Which pose the face takes. A face that shows a state the robot is not in is worse than
/// no face, so each row of the design's table is here, and so is their order.
@MainActor
@Suite("Reachy face state")
struct ReachyFaceStateTests {
    typealias Situation = ReachyFaceState.Situation

    private struct Row {
        let name: String
        let pose: ReachyFacePose
        let apply: (inout Situation) -> Void
    }

    /// The table, first row first.
    private static let rows = [
        Row(name: "unreachable", pose: .lost) { $0.isUnreachable = true },
        Row(name: "fault", pose: .lost) { $0.hasFault = true },
        Row(name: "no status", pose: .neutral) { $0.hasStatus = false },
        Row(name: "waking up", pose: .waking) { $0.powerTransition = .wakingUp },
        Row(name: "backend stopped", pose: .asleep) { $0.isBackendRunning = false },
        Row(name: "gravity compensation", pose: .neutral) { $0.motorMode = .gravityCompensation },
        Row(name: "speaking", pose: .speaking) { $0.conversation = .live(.speaking) },
        Row(name: "move", pose: .moving) { $0.isMoving = true },
        Row(name: "held", pose: .neutral) { $0.isHeld = true },
        Row(name: "nothing", pose: .ready) { _ in },
    ]

    @Test("each row gives its pose")
    func rowsAlone() {
        for row in Self.rows {
            var situation = Situation()
            row.apply(&situation)
            #expect(ReachyFaceState.pose(in: situation) == row.pose, "\(row.name)")
        }
    }

    /// Every later condition holds too, so a row that moves down the list goes red.
    @Test("the first matching row wins")
    func rowsInOrder() {
        for index in Self.rows.indices {
            var situation = Situation()
            for row in Self.rows[index...] {
                row.apply(&situation)
            }
            #expect(ReachyFaceState.pose(in: situation) == Self.rows[index].pose, "\(Self.rows[index].name)")
        }
    }

    @Test("a power change waits, up or down", arguments: [
        (RobotSession.PowerTransition.startingBackend, ReachyFacePose.waking),
        (.wakingUp, .waking),
        (.goingToSleep, .settling),
        (.stoppingBackend, .settling),
    ])
    func powerTransitions(_ transition: RobotSession.PowerTransition, _ pose: ReachyFacePose) {
        #expect(ReachyFaceState.pose(in: Situation(powerTransition: transition)) == pose)
    }

    @Test("a robot that names no motor mode is not called asleep")
    func unknownMotors() {
        #expect(ReachyFaceState.pose(in: Situation(motorMode: nil)) == .neutral)
        #expect(ReachyFaceState.pose(in: Situation(motorMode: .disabled)) == .asleep)
    }

    @Test("a live conversation shows its turn", arguments: [
        (ConversationTurn.listening, ReachyFacePose.listening),
        (.thinking, .thinking),
        (.speaking, .speaking),
        (.ready, .ready),
        (.unknown("summarising"), .neutral),
    ])
    func turns(_ turn: ConversationTurn, _ pose: ReachyFacePose) {
        #expect(ReachyFaceState.pose(in: Situation(conversation: .live(turn))) == pose)
    }

    @Test("a live conversation with no turn claims nothing")
    func noTurn() {
        #expect(ReachyFaceState.pose(in: Situation(conversation: .live(nil))) == .neutral)
    }

    // MARK: From a session

    private func pose(_ session: RobotSession) -> ReachyFacePose {
        ReachyFaceState.pose(session: session, conversation: nil)
    }

    @Test("a session gives each source its field")
    func sessions() {
        #expect(pose(.preview()) == .ready)
        #expect(pose(.preview(phase: .unreachable(.preview))) == .lost)
        #expect(pose(.preview(status: .preview(error: "Power supply not connected"))) == .lost)
        #expect(pose(.preview(status: nil)) == .neutral)
        #expect(pose(.preview(powerTransition: .goingToSleep)) == .settling)
        #expect(pose(.preview(status: .preview(state: .stopped))) == .asleep)
        #expect(pose(.preview(status: .preview(motorMode: .disabled))) == .asleep)
        #expect(pose(.preview(status: .preview(motorMode: .gravityCompensation))) == .neutral)
        #expect(pose(.preview(moveActivity: .playing(.preview(move: "dizzy_spin")))) == .moving)
        #expect(pose(.preview(runningApp: .previewConversation)) == .neutral)
    }

    @Test("a teleop surface holds the robot for as long as it is open")
    func teleop() async {
        let session = RobotSession.preview()
        let visit = session.beginTeleop()
        #expect(pose(session) == .neutral)

        // Not driven, so the end sends the robot nothing.
        await session.endTeleop(visit, drove: false)
        #expect(pose(session) == .ready)
    }

    @Test("an app that ended does not hold the robot")
    func endedApp() {
        let crashed = RobotAppStatus(app: .previewConversation, state: .error)
        #expect(pose(.preview(runningApp: crashed)) == .ready)
    }

    // MARK: On the conversation screen

    @Test("the conversation screen follows a live conversation")
    func conversationScreen() {
        let session = RobotSession.preview(runningApp: .previewConversation)
        let live = ConversationModel.preview(turn: .thinking)
        #expect(ReachyFaceState.conversationPose(session: session, model: live) == .thinking)

        let ended = ConversationModel.preview(turn: .speaking, phase: .interrupted)
        #expect(ReachyFaceState.conversationPose(session: session, model: ended) == .neutral)
    }

    @Test("a robot that went away beats the turn it had")
    func conversationWithoutARobot() {
        let session = RobotSession.preview(phase: .unreachable(.preview), runningApp: .previewConversation)
        let model = ConversationModel.preview(turn: .speaking)
        #expect(ReachyFaceState.conversationPose(session: session, model: model) == .lost)
    }

    @Test("only the speaker of the pose moves it")
    func levels() {
        let user = ConversationLevel(role: .user, rms: 0.4)
        let robot = ConversationLevel(role: .assistant, rms: 0.7)

        #expect(ReachyFaceState.level(user, for: .listening) == 0.4)
        #expect(ReachyFaceState.level(robot, for: .listening) == nil)
        #expect(ReachyFaceState.level(robot, for: .speaking) == 0.7)
        #expect(ReachyFaceState.level(user, for: .speaking) == nil)
        #expect(ReachyFaceState.level(robot, for: .ready) == nil)
        #expect(ReachyFaceState.level(nil, for: .speaking) == nil)
    }
}

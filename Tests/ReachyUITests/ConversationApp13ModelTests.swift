import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// What the conversation settings do with conversation app 1.3.0: a voice read back after
/// it was saved, a personality that something else changed, and the gestures.
@MainActor
@Suite("Conversation settings on app 1.3")
struct ConversationApp13ModelTests {
    private static let app = RobotApp.preview(name: "reachy_mini_conversation_app", installed: true)

    /// What the robot answers, so that a test can change it between two readings.
    private final class Robot {
        var personality = "default"
        var voice = "alloy"
        var readings = 0
    }

    private func session() -> RobotSession {
        .preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
    }

    private func voices(
        _ robot: Robot,
        applyVoice: @escaping ConversationVoiceModel.ApplyVoice = { _, _, _ in nil }
    ) -> ConversationVoiceModel {
        ConversationVoiceModel(
            readPersonalities: { _, _ in
                robot.readings += 1
                return ConversationPersonalities(
                    choices: ["default", "chef_bot_appetit"],
                    current: robot.personality,
                    startup: "default"
                )
            },
            applyPersonality: { _, _, _, _ in },
            readVoices: { _, _ in ["alloy", "coral"] },
            readCurrentVoice: { _, _ in robot.voice },
            applyVoiceCommand: applyVoice
        )
    }

    @Test("a saved voice shows what the app answers")
    func readsTheVoiceBack() async {
        let robot = Robot()
        let model = voices(robot) { _, _, voice in
            robot.voice = voice
            return "Voice changed."
        }
        await model.load(app: Self.app, session: session())

        await model.apply(voice: "coral", app: Self.app, session: session())

        #expect(model.currentVoice == "coral")
        #expect(model.failure == nil)
    }

    /// The app answers `ok` for a voice it could not set.
    @Test("a voice that did not take keeps the old one and gives the app's reason")
    func reportsAVoiceThatDidNotTake() async {
        let model = voices(Robot()) { _, _, _ in "Failed to change voice: no session" }
        await model.load(app: Self.app, session: session())

        await model.apply(voice: "coral", app: Self.app, session: session())

        #expect(model.currentVoice == "alloy")
        #expect(model.failure == "Failed to change voice: no session")
    }

    @Test("a personality that a hat changed is read, with its voice and its language")
    func followsTheRobot() async {
        let robot = Robot()
        let model = voices(robot)
        await model.load(app: Self.app, session: session())
        robot.personality = "chef_bot_appetit"
        robot.voice = "coral"
        var languageReadings = 0

        await model.follow(announced: "chef_bot_appetit", app: Self.app, session: session()) {
            languageReadings += 1
        }

        #expect(model.personalities?.current == "chef_bot_appetit")
        #expect(model.currentVoice == "coral")
        #expect(languageReadings == 1)
    }

    /// The announcement comes once, so a write in flight must not swallow it.
    @Test("a hat changed while a voice is being saved is still read")
    func followsDuringAWrite() async {
        let robot = Robot()
        let session = session()
        var model: ConversationVoiceModel?
        model = voices(robot) { _, _, voice in
            robot.personality = "chef_bot_appetit"
            await model?.follow(announced: "chef_bot_appetit", app: Self.app, session: session)
            robot.voice = voice
            return nil
        }
        await model?.load(app: Self.app, session: session)

        await model?.apply(voice: "coral", app: Self.app, session: session)

        #expect(model?.personalities?.current == "chef_bot_appetit")
        #expect(model?.currentVoice == "coral")
    }

    @Test("an announcement of the personality on screen asks the robot nothing")
    func ignoresItsOwnChange() async {
        let robot = Robot()
        let model = voices(robot)
        await model.load(app: Self.app, session: session())

        await model.follow(announced: "default", app: Self.app, session: session())
        await model.follow(announced: nil, app: Self.app, session: session())

        #expect(robot.readings == 1)
    }

    private func settings(_ gestures: ConversationGestures?) -> ConversationSettingsModel {
        var seams = ConversationSettingsModel.Seams()
        seams.readLanguages = { _, _ in throw ConversationFailure.methodNotFound }
        seams.readMemory = { _, _ in throw ConversationFailure.methodNotFound }
        seams.readVision = { _, _ in throw ConversationFailure.methodNotFound }
        seams.readGestures = { _, _ in gestures }
        seams.setGesturesEnabled = { _, _, enabled in enabled }
        seams.setGesturesLevel = { _, _, _ in .whenNecessary }
        return ConversationSettingsModel(seams: seams)
    }

    @Test("the gestures are read, and show what the app answered")
    func switchesGestures() async {
        let model = settings(ConversationGestures(isEnabled: true, level: .whenSure))
        await model.load(app: Self.app, session: session())
        #expect(model.offersAnything)

        await model.setGesturesLevel(.everySentence, app: Self.app, session: session())
        await model.setGesturesEnabled(false, app: Self.app, session: session())

        // The stub settles on a level of its own, and that is the one on screen.
        #expect(model.gestures == ConversationGestures(isEnabled: false, level: .whenNecessary))
        #expect(model.failure == nil)
    }

    @Test("an app without gestures offers none and reports nothing")
    func olderApp() async {
        let model = settings(nil)

        await model.load(app: Self.app, session: session())

        #expect(!model.offersAnything)
        #expect(model.readFailure == nil)
    }

    @Test("each known level has a title of its own")
    func levelTitles() {
        let titles = ConversationGestures.Level.known.map(ConversationGesturesSection.title(of:))
        #expect(Set(titles).count == 4)
    }
}

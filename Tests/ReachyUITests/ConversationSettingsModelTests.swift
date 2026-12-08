import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// The language, memory and camera settings of conversation app 1.2.0.
@MainActor
@Suite("Conversation settings model")
struct ConversationSettingsModelTests {
    private static let app = RobotApp.preview(
        name: "reachy_mini_conversation_app",
        installed: true,
        customAppURL: "http://0.0.0.0:7860/"
    )

    private func session() -> RobotSession {
        .preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
    }

    private static let languages = ConversationLanguages(
        current: "auto",
        choices: [ConversationLanguages.Choice(code: "fr", name: "French", nativeName: "Français")]
    )

    private static let memory = ConversationMemory(
        facts: [
            .init(id: "a", text: "Likes tea"),
            .init(id: "b", text: "Has a cat"),
        ],
        capacity: 60,
        isEnabled: true
    )

    private func seams() -> ConversationSettingsModel.Seams {
        var seams = ConversationSettingsModel.Seams()
        seams.readLanguages = { _, _ in Self.languages }
        seams.setLanguage = { _, _, code, _ in ConversationLanguages(current: code, choices: Self.languages.choices) }
        seams.readMemory = { _, _ in Self.memory }
        seams.forgetMemory = { _, _, _ in }
        seams.clearMemory = { _, _ in }
        seams.setMemoryEnabled = { _, _, enabled in enabled }
        seams.readVision = { _, _ in ConversationVision(isEnabled: true) }
        seams.setVisionEnabled = { _, _, enabled in ConversationVision(isEnabled: enabled) }
        seams.readGestures = { _, _ in nil }
        seams.setGesturesEnabled = { _, _, enabled in enabled }
        seams.setGesturesLevel = { _, _, level in level }
        return seams
    }

    @Test("an app with all three settings shows all three")
    func readsEverySetting() async {
        let model = ConversationSettingsModel(seams: seams())

        await model.load(app: Self.app, session: session())

        #expect(model.languages == Self.languages)
        #expect(model.memory == Self.memory)
        #expect(model.vision == ConversationVision(isEnabled: true))
        #expect(model.readFailure == nil)
    }

    /// An app before 1.2.0 answers `-32601` for each. That is no failure, and no
    /// section is drawn.
    @Test("an app without the settings offers none and reports nothing")
    func olderAppOffersNothing() async {
        var seams = seams()
        seams.readLanguages = { _, _ in throw ConversationFailure.methodNotFound }
        seams.readMemory = { _, _ in throw ConversationFailure.methodNotFound }
        seams.readVision = { _, _ in throw ConversationFailure.methodNotFound }
        let model = ConversationSettingsModel(seams: seams)

        await model.load(app: Self.app, session: session())

        #expect(!model.offersAnything)
        #expect(model.readFailure == nil)
    }

    /// `vision.*` is registered only when the camera tool's dependencies are there, so
    /// an app can have the language and the memory without it.
    @Test("one missing setting does not take the others with it")
    func eachSettingStandsAlone() async {
        var seams = seams()
        seams.readVision = { _, _ in throw ConversationFailure.methodNotFound }
        let model = ConversationSettingsModel(seams: seams)

        await model.load(app: Self.app, session: session())

        #expect(model.languages != nil)
        #expect(model.memory != nil)
        #expect(model.vision == nil)
    }

    @Test("a failed read is reported, and the other settings still load")
    func reportsAFailedRead() async {
        var seams = seams()
        seams.readMemory = { _, _ in
            throw ConversationFailure.rejected(code: -32000, reason: .memoryUnavailable, message: "disk full")
        }
        let model = ConversationSettingsModel(seams: seams)

        await model.load(app: Self.app, session: session())

        #expect(model.memory == nil)
        #expect(model.languages != nil)
        #expect(model.readFailure != nil)
    }

    /// The memory section is missing because its reading failed. A later change of
    /// another setting does not take away the sentence that says why.
    @Test("a later change keeps a failed reading in view")
    func keepsAFailedReadThroughAChange() async {
        var seams = seams()
        seams.readMemory = { _, _ in throw ConversationFailure.timedOut }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.setVisionEnabled(false, app: Self.app, session: session())

        #expect(model.memory == nil)
        #expect(model.readFailure != nil)
        #expect(model.failure == nil)
    }

    /// The picker shows what the app settled on.
    @Test("a new language shows what the app answered")
    func setsTheLanguage() async {
        var sent: [String] = []
        var seams = seams()
        seams.setLanguage = { _, _, code, _ in
            sent.append(code)
            return ConversationLanguages(current: code, choices: Self.languages.choices)
        }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.setLanguage("fr", app: Self.app, session: session())

        #expect(sent == ["fr"])
        #expect(model.currentLanguage == "fr")
    }

    /// `language.set` takes any two-letter code, and the list names only some. A picker
    /// with no row for its selection shows nothing, so the model names the language.
    @Test("a language the list does not have is named for the picker")
    func namesAnUnlistedLanguage() async {
        var seams = seams()
        seams.readLanguages = { _, _ in ConversationLanguages(current: "nl", choices: Self.languages.choices) }
        let model = ConversationSettingsModel(seams: seams)

        await model.load(app: Self.app, session: session())

        #expect(model.unlistedLanguage == "nl")
    }

    @Test("a listed language and automatic need no extra row")
    func listedLanguagesNeedNoRow() async {
        let model = ConversationSettingsModel(seams: seams())
        await model.load(app: Self.app, session: session())
        #expect(model.unlistedLanguage == nil)

        await model.setLanguage("fr", app: Self.app, session: session())

        #expect(model.unlistedLanguage == nil)
    }

    /// The new personality has a language of its own. The picker shows it, and a choice
    /// of the old language is sent rather than taken for the language already set.
    @Test("a change of personality reads the language again")
    func rereadsTheLanguageAfterAPersonalityChange() async {
        let choices = [
            ConversationLanguages.Choice(code: "en", name: "English", nativeName: "English"),
            ConversationLanguages.Choice(code: "fr", name: "French", nativeName: "Français"),
        ]
        @MainActor final class Robot {
            var profile = "guide"
        }
        let robot = Robot()
        var sent: [String] = []
        var seams = seams()
        seams.readLanguages = { _, _ in
            ConversationLanguages(current: robot.profile == "guide" ? "fr" : "en", choices: choices)
        }
        seams.setLanguage = { _, _, code, _ in
            sent.append(code)
            return ConversationLanguages(current: code, choices: choices)
        }
        let model = ConversationSettingsModel(seams: seams)
        let voices = ConversationVoiceModel(
            readPersonalities: { _, _ in ConversationPersonalities(choices: ["guide", "new"], current: robot.profile) },
            readVoices: { _, _ in [] },
            readCurrentVoice: { _, _ in nil }
        )
        let session = session()
        await voices.load(app: Self.app, session: session)
        await model.load(app: Self.app, session: session)

        robot.profile = "new"
        await voices.refresh(app: Self.app, session: session) {
            await model.personalityChanged(app: Self.app, session: session)
        }
        #expect(model.currentLanguage == "en")
        await model.setLanguage("fr", app: Self.app, session: session)

        #expect(sent == ["fr"])
        #expect(model.currentLanguage == "fr")
    }

    /// A personality with a language of its own keeps a new one to itself, as on the
    /// app's own page, so the languages of the other personalities stay.
    @Test("a personality with its own language changes only its own")
    func keepsTheChangeToAPersonalityWithItsOwnLanguage() async {
        var scopes: [ConversationLanguages.Scope] = []
        var seams = seams()
        seams.readLanguages = { _, _ in
            ConversationLanguages(current: "fr", personalityLanguage: "fr", choices: Self.languages.choices)
        }
        seams.setLanguage = { _, _, code, scope in
            scopes.append(scope)
            return ConversationLanguages(current: code, personalityLanguage: code, choices: Self.languages.choices)
        }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.setLanguage("de", app: Self.app, session: session())

        #expect(scopes == [.personality])
    }

    /// With no language of its own, the personality uses the one for all, and so does
    /// the change, which is what the app's own page sends there too.
    @Test("a personality with no language of its own changes the one for all")
    func changesTheLanguageForAll() async {
        var scopes: [ConversationLanguages.Scope] = []
        var seams = seams()
        seams.setLanguage = { _, _, code, scope in
            scopes.append(scope)
            return ConversationLanguages(current: code, choices: Self.languages.choices)
        }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.setLanguage("fr", app: Self.app, session: session())

        #expect(scopes == [.everyPersonality])
    }

    /// The app restarts its voice backend on every change, so the same language twice
    /// would restart it for nothing.
    @Test("the language already set is not sent again")
    func skipsTheSameLanguage() async {
        var sent = 0
        var seams = seams()
        seams.setLanguage = { _, _, code, _ in
            sent += 1
            return ConversationLanguages(current: code, choices: [])
        }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.setLanguage("auto", app: Self.app, session: session())

        #expect(sent == 0)
    }

    @Test("a forgotten fact leaves the list, and only after the app forgot it")
    func forgetsAFact() async {
        var forgotten: [String] = []
        var seams = seams()
        seams.forgetMemory = { _, _, id in forgotten.append(id) }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.forget(Self.memory.facts[0], app: Self.app, session: session())

        #expect(forgotten == ["a"])
        #expect(model.memory?.facts.map(\.id) == ["b"])
    }

    @Test("a refused forget keeps the fact on screen and says why")
    func refusedForgetKeepsTheFact() async {
        var seams = seams()
        seams.forgetMemory = { _, _, _ in
            throw ConversationFailure.rejected(code: -32000, reason: .memoryUnavailable, message: "disk full")
        }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.forget(Self.memory.facts[0], app: Self.app, session: session())

        #expect(model.memory?.facts.count == 2)
        #expect(model.failure != nil)
    }

    @Test("clearing empties the list and keeps the switch")
    func clearsTheMemory() async {
        let model = ConversationSettingsModel(seams: seams())
        await model.load(app: Self.app, session: session())

        await model.clearMemory(app: Self.app, session: session())

        #expect(model.memory?.facts.isEmpty == true)
        #expect(model.memory?.isEnabled == true)
    }

    /// The dialog captures as nothing in a reference, so its copy is read here.
    @Test("the confirmation names how many facts go")
    func confirmationNamesTheCount() async {
        let model = ConversationSettingsModel(seams: seams())
        await model.load(app: Self.app, session: session())

        #expect(String(localized: model.clearConfirmation.message).contains("2"))
    }

    @Test("the memory switch shows what the app answered")
    func switchesMemory() async {
        var seams = seams()
        // The app keeps memory on whatever is asked: the switch must not claim off.
        seams.setMemoryEnabled = { _, _, _ in true }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.setMemoryEnabled(false, app: Self.app, session: session())

        #expect(model.memory?.isEnabled == true)
        #expect(model.memory?.facts.count == 2)
    }

    @Test("a refused camera switch keeps the switch where it was and says why")
    func refusedCameraSwitch() async {
        var seams = seams()
        seams.readVision = { _, _ in ConversationVision(isEnabled: false, isForcedOff: true) }
        seams.setVisionEnabled = { _, _, _ in
            throw ConversationFailure.rejected(code: -32000, reason: .cameraForcedOff, message: "--no-camera")
        }
        let model = ConversationSettingsModel(seams: seams)
        await model.load(app: Self.app, session: session())

        await model.setVisionEnabled(true, app: Self.app, session: session())

        #expect(model.vision == ConversationVision(isEnabled: false, isForcedOff: true))
        #expect(model.failure != nil)
    }
}

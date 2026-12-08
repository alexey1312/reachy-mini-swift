import Foundation
import ReachyKit

/// The conversation app's language, long-term memory and camera switch (app 1.2.0), and
/// its gestures (app 1.3.0).
///
/// Each of them is read on its own, so an app that has one and not another shows
/// the one it has: `vision.*` is registered only when the camera tool's dependencies are
/// there. An app that answers `-32601` has no such setting, and its section is not drawn.
/// Any other failure is reported beside the controls, the shape `ConversationVoiceModel`
/// uses, and the controls stay. A failed reading has a slot of its own (`readFailure`):
/// a later change clears `failure`, and the section the reading would have drawn is
/// still missing.
@MainActor
@Observable
final class ConversationSettingsModel {
    typealias ReadLanguages = @MainActor (RobotSession, RobotApp) async throws -> ConversationLanguages
    typealias SetLanguage = @MainActor (RobotSession, RobotApp, String, ConversationLanguages.Scope) async throws
        -> ConversationLanguages
    typealias ReadMemory = @MainActor (RobotSession, RobotApp) async throws -> ConversationMemory
    typealias ForgetMemory = @MainActor (RobotSession, RobotApp, String) async throws -> Void
    typealias ClearMemory = @MainActor (RobotSession, RobotApp) async throws -> Void
    typealias SetMemoryEnabled = @MainActor (RobotSession, RobotApp, Bool) async throws -> Bool
    typealias ReadVision = @MainActor (RobotSession, RobotApp) async throws -> ConversationVision
    typealias SetVisionEnabled = @MainActor (RobotSession, RobotApp, Bool) async throws -> ConversationVision

    typealias ReadGestures = @MainActor (RobotSession, RobotApp) async throws -> ConversationGestures?
    typealias SetGesturesEnabled = @MainActor (RobotSession, RobotApp, Bool) async throws -> Bool
    typealias SetGesturesLevel = @MainActor (RobotSession, RobotApp, ConversationGestures.Level) async throws
        -> ConversationGestures.Level

    struct Seams {
        var readLanguages: ReadLanguages = { try await $0.conversationLanguages(for: $1) }
        var setLanguage: SetLanguage = { try await $0.setConversationLanguage($2, scope: $3, for: $1) }
        var readMemory: ReadMemory = { try await $0.conversationMemory(for: $1) }
        var forgetMemory: ForgetMemory = { try await $0.forgetConversationMemory(id: $2, for: $1) }
        var clearMemory: ClearMemory = { try await $0.clearConversationMemory(for: $1) }
        var setMemoryEnabled: SetMemoryEnabled = { try await $0.setConversationMemoryEnabled($2, for: $1) }
        var readVision: ReadVision = { try await $0.conversationVision(for: $1) }
        var setVisionEnabled: SetVisionEnabled = { try await $0.setConversationVisionEnabled($2, for: $1) }
        var readGestures: ReadGestures = { try await $0.conversationStatus(for: $1).gestures }
        var setGesturesEnabled: SetGesturesEnabled = { try await $0.setConversationGesturesEnabled($2, for: $1) }
        var setGesturesLevel: SetGesturesLevel = { try await $0.setConversationGesturesLevel($2, for: $1) }
    }

    /// Nil until the app answers, and for good after an app with no such setting.
    var languages: ConversationLanguages?
    var memory: ConversationMemory?
    var vision: ConversationVision?
    var gestures: ConversationGestures?
    var hasLoaded = false
    var isBusy = false
    /// Beside the controls, never in place of them. The next change clears it.
    var failure: String?
    /// Why a setting was not read. Only the next reading clears it.
    var readFailure: String?

    let seams: Seams

    init(seams: Seams = Seams()) {
        self.seams = seams
    }

    /// Whether the app has any of them. An app before 1.2.0 has none.
    var offersAnything: Bool {
        languages != nil || memory != nil || vision != nil || gestures != nil
    }

    /// The language the picker shows: a code, or `auto`.
    var currentLanguage: String {
        languages?.current ?? ConversationLanguages.automatic
    }

    /// The language the app uses when its list of choices does not have it.
    ///
    /// `language.set` takes any two-letter code, and the list holds only the languages
    /// the speech service names. A picker with no row for its selection shows nothing,
    /// so the sheet adds a row for this one.
    var unlistedLanguage: String? {
        guard let languages,
              languages.current != ConversationLanguages.automatic,
              !languages.choices.contains(where: { $0.code == languages.current })
        else { return nil }
        return languages.current
    }

    /// The copy for Clear lives on the model, because a `confirmationDialog` captures
    /// as nothing in a reference image, and only a model test can read it.
    var clearConfirmation: Confirmation {
        Confirmation(
            title: .reachy("Forget everything Reachy remembers?"),
            message: .reachy(
                "Reachy forgets \(memory?.facts.count ?? 0) facts. Nothing on the robot or on this device keeps a copy."
            ),
            confirm: .reachy("Forget all")
        )
    }

    /// Safe to call from `.task` on every appearance.
    func load(app: RobotApp, session: RobotSession) async {
        guard !hasLoaded else { return }
        await refresh(app: app, session: session)
    }

    func refresh(app: RobotApp, session: RobotSession) async {
        failure = nil
        readFailure = nil
        languages = await read { try await self.seams.readLanguages(session, app) }
        memory = await read { try await self.seams.readMemory(session, app) }
        vision = await read { try await self.seams.readVision(session, app) }
        gestures = await read { try await self.seams.readGestures(session, app) } ?? nil
        hasLoaded = true
    }

    /// Reads the language again after a change of personality.
    ///
    /// A personality can have a language of its own, and `language.get` answers the
    /// language of the personality in use. Without a new reading, the picker keeps the
    /// last personality's language, and a choice of the language it shows is not sent.
    func personalityChanged(app: RobotApp, session: RobotSession) async {
        guard languages != nil else { return }
        if let languages = await read({ try await self.seams.readLanguages(session, app) }) {
            self.languages = languages
        }
    }

    /// The app saves the language and restarts its voice backend, so the conversation
    /// reconnects. The picker shows what the app answers, not what was asked for.
    ///
    /// A personality with a language of its own gets the new one alone, as on the
    /// app's own page. A language for every personality drops those of their own.
    func setLanguage(_ code: String, app: RobotApp, session: RobotSession) async {
        guard code != currentLanguage else { return }
        let scope = languages?.scopeOfChange ?? .everyPersonality
        await run { self.languages = try await self.seams.setLanguage(session, app, code, scope) }
    }

    func setMemoryEnabled(_ enabled: Bool, app: RobotApp, session: RobotSession) async {
        guard let memory else { return }
        await run {
            let settled = try await self.seams.setMemoryEnabled(session, app, enabled)
            self.memory = ConversationMemory(facts: memory.facts, capacity: memory.capacity, isEnabled: settled)
        }
    }

    /// The row goes only after the app forgot the fact, so a refusal leaves it on screen.
    func forget(_ fact: ConversationMemory.Fact, app: RobotApp, session: RobotSession) async {
        guard let memory else { return }
        await run {
            try await self.seams.forgetMemory(session, app, fact.id)
            self.memory = ConversationMemory(
                facts: memory.facts.filter { $0.id != fact.id },
                capacity: memory.capacity,
                isEnabled: memory.isEnabled
            )
        }
    }

    func clearMemory(app: RobotApp, session: RobotSession) async {
        guard let memory else { return }
        await run {
            try await self.seams.clearMemory(session, app)
            self.memory = ConversationMemory(facts: [], capacity: memory.capacity, isEnabled: memory.isEnabled)
        }
    }

    func setVisionEnabled(_ enabled: Bool, app: RobotApp, session: RobotSession) async {
        guard vision != nil else { return }
        await run { self.vision = try await self.seams.setVisionEnabled(session, app, enabled) }
    }

    func setGesturesEnabled(_ enabled: Bool, app: RobotApp, session: RobotSession) async {
        guard gestures != nil else { return }
        await run { self.gestures?.isEnabled = try await self.seams.setGesturesEnabled(session, app, enabled) }
    }

    func setGesturesLevel(_ level: ConversationGestures.Level, app: RobotApp, session: RobotSession) async {
        guard let gestures, gestures.level != level else { return }
        await run { self.gestures?.level = try await self.seams.setGesturesLevel(session, app, level) }
    }

    // MARK: -

    /// One reading. `-32601` is an app with no such setting, which is no failure.
    private func read<Value>(_ work: () async throws -> Value) async -> Value? {
        do {
            return try await work()
        } catch ConversationFailure.methodNotFound {
            return nil
        } catch {
            readFailure.recordDaemonFailure(error)
            return nil
        }
    }

    private func run(_ work: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        failure = nil
        do {
            try await work()
        } catch {
            failure.recordDaemonFailure(error)
        }
    }
}

#if DEBUG
    extension ConversationSettingsModel {
        /// A model already in its end state, for a preview.
        static func preview(
            languages: ConversationLanguages? = .preview,
            memory: ConversationMemory? = .preview,
            vision: ConversationVision? = ConversationVision(isEnabled: true),
            gestures: ConversationGestures? = nil,
            failure: String? = nil,
            readFailure: String? = nil
        ) -> ConversationSettingsModel {
            let model = ConversationSettingsModel()
            model.languages = languages
            model.memory = memory
            model.vision = vision
            model.gestures = gestures
            model.failure = failure
            model.readFailure = readFailure
            model.hasLoaded = true
            return model
        }
    }

    extension ConversationLanguages {
        static let preview = ConversationLanguages(
            current: ConversationLanguages.automatic,
            defaultLanguage: ConversationLanguages.automatic,
            choices: [
                Choice(code: "en", name: "English", nativeName: "English", flag: "🇬🇧"),
                Choice(code: "fr", name: "French", nativeName: "Français", flag: "🇫🇷"),
                Choice(code: "de", name: "German", nativeName: "Deutsch", flag: "🇩🇪"),
                Choice(code: "ja", name: "Japanese", nativeName: "日本語", flag: "🇯🇵"),
            ]
        )
    }

    extension ConversationMemory {
        static let preview = ConversationMemory(
            facts: [
                Fact(id: "m1", text: "Alex likes green tea in the afternoon."),
                Fact(id: "m2", text: "The cat is called Pixel."),
                Fact(id: "m3", text: "Alex is learning Japanese."),
            ],
            capacity: 60,
            isEnabled: true
        )
    }
#endif

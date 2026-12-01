import Foundation
import ReachyKit

/// One personality being written: a new one, a change to one a person wrote, or a
/// copy of one that ships with the app.
@MainActor
@Observable
final class PersonaEditorModel {
    enum Mode: Equatable {
        case create
        /// A personality a person wrote. Its name stays, and the save overwrites it.
        case edit(ConversationPersona)
        /// A personality that ships with the app. The app keeps those read-only,
        /// so the save writes a new one under another name.
        case copy(of: ConversationPersona)
    }

    typealias Save = @MainActor (RobotSession, RobotApp, ConversationPersonaDraft, Bool) async throws -> String
    typealias Apply = @MainActor (RobotSession, RobotApp, String, Bool) async throws -> Void
    typealias ReadVoices = @MainActor (RobotSession, RobotApp) async throws -> [String]

    let mode: Mode
    var draft: ConversationPersonaDraft
    /// Switch Reachy to the saved personality. For the one in use, this applies the
    /// change, because the app reads a profile only when it applies it.
    var appliesAfterSaving: Bool
    var voices: [String] = []
    var voiceFailure: String?
    var failure: String?
    var isSaving = false
    /// The identifier from the robot after a successful save.
    var savedName: String?
    /// The draft came back from this device's store.
    private(set) var isRestoredDraft = false
    /// Pollen's Space, for a new personality only: a change and a copy start from
    /// text that exists, and generating would replace it.
    let generation: PersonaGenerationModel?

    private var isReadingVoices = false
    private let original: ConversationPersonaDraft
    private let isCurrent: Bool
    private let save: Save
    private let apply: Apply
    private let readCurrent: ConversationVoiceModel.ReadPersonalities
    private let readVoices: ReadVoices
    private let drafts: PersonaDraftStore?
    /// The names of the reader's own personalities, so a generated one takes a free name.
    private let takenNames: Set<String>

    init(
        mode: Mode,
        currentName: String? = nil,
        generation: PersonaGenerationModel? = nil,
        takenNames: Set<String> = [],
        drafts: PersonaDraftStore? = PersonaDraftStore(),
        save: @escaping Save = { try await $0.saveConversationPersona($2, overwrite: $3, for: $1) },
        apply: @escaping Apply = { session, app, name, force in
            _ = try await session.applyConversationPersonality(named: name, persist: false, force: force, for: app)
        },
        readCurrent: @escaping ConversationVoiceModel.ReadPersonalities = { session, app in
            try await session.conversationPersonalities(for: app)
        },
        readVoices: @escaping ReadVoices = { try await $0.conversationVoices(for: $1) }
    ) {
        self.mode = mode
        self.generation = mode == .create ? generation : nil
        self.takenNames = takenNames
        self.drafts = drafts
        self.save = save
        self.apply = apply
        self.readCurrent = readCurrent
        self.readVoices = readVoices
        var restored = false
        var current = false
        let start: ConversationPersonaDraft
        switch mode {
        case .create:
            let kept = drafts?.draft()
            start = ConversationPersonaDraft()
            restored = kept != nil
            draft = kept ?? start
        case let .edit(persona):
            start = Self.draft(from: persona, name: persona.bareName)
            current = persona.name == currentName
            draft = start
        case let .copy(of: persona):
            var copy = Self.draft(from: persona, name: persona.bareName + "_copy")
            copy.toolsText = persona.toolsText
            start = copy
            draft = start
        }
        original = start
        isCurrent = current
        isRestoredDraft = restored
        // On by default wherever the toggle shows: a new personality is written to be
        // used, and a change to the one in use is wanted now.
        if case .edit = mode {
            appliesAfterSaving = current
        } else {
            appliesAfterSaving = true
        }
    }

    private static func draft(from persona: ConversationPersona, name: String) -> ConversationPersonaDraft {
        ConversationPersonaDraft(
            name: name,
            instructions: persona.instructions,
            greeting: persona.greeting,
            voice: persona.usesDefaultVoice ? nil : persona.voice
        )
    }

    /// The name is fixed for a personality that exists: the app keeps it as a folder.
    var nameIsEditable: Bool {
        if case .edit = mode {
            return false
        }
        return true
    }

    /// Whether the toggle has a question to ask. A change to a personality that is
    /// not in use has nothing to apply.
    var offersApplying: Bool {
        if case .edit = mode {
            return isCurrent
        }
        return true
    }

    /// The robot's voices, and the draft's own when the list does not have it: a
    /// voice set through the app's own page can be missing from `voices.list`.
    var voiceChoices: [String] {
        guard let voice = draft.voice, !voices.contains(voice) else { return voices }
        return [voice] + voices
    }

    var isChanged: Bool {
        draft != original
    }

    var nameIsValid: Bool {
        ConversationPersonaDraft.isValidName(draft.name)
    }

    var canSave: Bool {
        guard !isSaving, savedName == nil, generation?.writing != .writing, nameIsValid,
              draft.hasInstructions else { return false }
        // A copy may be saved as it is: it is a new personality all the same.
        if case .copy = mode {
            return true
        }
        return isChanged
    }

    func loadVoices(app: RobotApp, session: RobotSession) async {
        guard voices.isEmpty, !isReadingVoices else { return }
        isReadingVoices = true
        defer { isReadingVoices = false }
        do {
            voices = try await readVoices(session, app)
            voiceFailure = nil
        } catch {
            voiceFailure = PersonaFailureCaption.message(for: error) ?? voiceFailure
        }
    }

    /// Saves, then applies when asked. A failure keeps the editor open with the text in it.
    func commit(app: RobotApp, session: RobotSession) async {
        guard canSave else { return }
        isSaving = true
        defer { isSaving = false }
        failure = nil
        let overwrite = if case .edit = mode {
            true
        } else {
            false
        }
        let robot = session.connectedRobotID
        let saved: String
        do {
            saved = try await save(session, app, draft, overwrite)
        } catch {
            failure = PersonaFailureCaption.message(for: error) ?? failure
            return
        }
        savedName = saved
        if mode == .create {
            drafts?.clear()
            await generation?.saved(as: saved, robot: robot)
        }
        if appliesAfterSaving, offersApplying {
            do {
                try await applySaved(app: app, session: session)
            } catch {
                // Saved and not applied: say so, and still close, because the
                // personality is on the robot and the list can apply it again.
                failure = PersonaFailureCaption.message(for: error) ?? failure
            }
        }
    }

    /// `force` reloads the personality in use, which is the only way the app reads a
    /// changed profile. A new one is applied as a switch. A change to the personality
    /// in use is applied only while the robot still uses it, because another client
    /// can switch to another personality while the editor is open.
    func applySaved(app: RobotApp, session: RobotSession) async throws {
        guard let savedName else { return }
        if isCurrent, try await readCurrent(session, app).current != savedName {
            return
        }
        try await apply(session, app, savedName, isCurrent)
    }

    /// The editor closes without a save. Only a new personality is kept.
    func leave() {
        guard mode == .create, savedName == nil else { return }
        drafts?.keep(draft)
        generation?.abandon()
    }

    /// Asks Pollen's Space for a personality and puts it in the fields. A failure
    /// leaves the fields as they were.
    func generate() async {
        guard let generation, !isSaving, savedName == nil else { return }
        let originalDraft = draft
        _ = await generation.generate(voices: voices, taken: takenNames) { generated in
            guard draft == originalDraft else { return false }
            draft = generated
            failure = nil
            isRestoredDraft = false
            return true
        }
    }

    /// Starts again from an empty page and forgets the kept draft.
    func discardDraft() {
        drafts?.clear()
        draft = ConversationPersonaDraft()
        isRestoredDraft = false
    }
}

#if DEBUG
    extension PersonaEditorModel {
        static func preview(
            _ mode: Mode = .create,
            draft: ConversationPersonaDraft? = nil,
            currentName: String? = nil,
            failure: String? = nil,
            isRestoredDraft: Bool = false,
            generation: PersonaGenerationModel? = nil
        ) -> PersonaEditorModel {
            let model = PersonaEditorModel(
                mode: mode,
                currentName: currentName,
                // A new personality offers Generate in the app, so its preview does too:
                // signed in and agreed, which is the state a reader meets every time after the first.
                generation: generation ?? .preview(),
                drafts: nil,
                save: { _, _, draft, _ in ConversationPersona.userPrefix + draft.name },
                apply: { _, _, _, _ in },
                readVoices: { _, _ in [] }
            )
            if let draft {
                model.draft = draft
            }
            model.voices = ["alloy", "verse", "coral"]
            model.failure = failure
            model.isRestoredDraft = isRestoredDraft
            return model
        }
    }
#endif

import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// The personality list and editor. The robot owns the list, so every change is
/// followed by a read, and a refusal keeps what the reader wrote.
@MainActor
@Suite("Persona models")
struct PersonaModelTests {
    private static let app = RobotApp.preview(
        name: "reachy_mini_conversation_app",
        installed: true,
        customAppURL: "http://0.0.0.0:7860/"
    )

    private func session() -> RobotSession {
        .preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
    }

    private static let catalogue = ConversationPersonaCatalogue.preview

    private static func persona(_ name: String) throws -> ConversationPersona {
        try #require(catalogue.personas.first { $0.name == name })
    }

    private func store() throws -> PersonaDraftStore {
        let defaults = try #require(UserDefaults(suiteName: "PersonaModelTests.\(UUID().uuidString)"))
        return PersonaDraftStore(defaults: defaults)
    }

    // MARK: List

    @Test("the list splits the reader's personalities from the app's")
    func splitsTheList() async {
        let model = PersonaListModel(read: { _, _ in Self.catalogue }, delete: { _, _, _ in })

        await model.load(app: Self.app, session: session())

        #expect(model.userMade.map(\.name) == ["user_personalities/garden_guide", "user_personalities/quiz_host"])
        #expect(model.builtIn.map(\.name) == ["default", "noir_detective"])
    }

    /// The app refuses both with `profile_in_use`, and one that ships with `not_deletable`.
    @Test("only a personality a person wrote and nobody uses can be deleted")
    func deletableRows() async throws {
        let model = PersonaListModel(read: { _, _ in Self.catalogue }, delete: { _, _, _ in })
        await model.load(app: Self.app, session: session())

        #expect(try model.canDelete(Self.persona("user_personalities/quiz_host")))
        #expect(try !model.canDelete(Self.persona("user_personalities/garden_guide")))
        #expect(try !model.canDelete(Self.persona("noir_detective")))
        #expect(try !model.canDelete(Self.persona("default")))
    }

    @Test("a locked app offers no delete at all")
    func lockedOffersNothing() async throws {
        let locked = ConversationPersonaCatalogue(
            personas: Self.catalogue.personas,
            isLocked: true,
            lockedTo: "default"
        )
        let model = PersonaListModel(read: { _, _ in locked }, delete: { _, _, _ in })
        await model.load(app: Self.app, session: session())

        #expect(model.isLocked)
        #expect(try !model.canDelete(Self.persona("user_personalities/quiz_host")))
    }

    @Test("a delete is followed by a read of the robot")
    func deleteRereads() async throws {
        var reads = 0
        var deleted: [String] = []
        let model = PersonaListModel(
            read: { _, _ in
                reads += 1
                return Self.catalogue
            },
            delete: { _, _, name in deleted.append(name) }
        )
        await model.load(app: Self.app, session: session())

        try await model.remove(Self.persona("user_personalities/quiz_host"), app: Self.app, session: session())

        #expect(deleted == ["user_personalities/quiz_host"])
        #expect(reads == 2)
    }

    @Test("an app without personalities.all is reported as old, not as failed")
    func oldAppIsUnsupported() async {
        let model = PersonaListModel(read: { _, _ in throw ConversationFailure.methodNotFound }, delete: { _, _, _ in })

        await model.load(app: Self.app, session: session())

        #expect(model.isUnsupported)
        #expect(model.failure == nil)
        #expect(!model.isLoading)
    }

    // MARK: Editor

    @Test("a new personality saves without overwriting and switches to it")
    func createsAndApplies() async throws {
        var saves: [(ConversationPersonaDraft, Bool)] = []
        var applied: [(String, Bool)] = []
        let model = try PersonaEditorModel(
            mode: .create,
            drafts: store(),
            save: { _, _, draft, overwrite in
                saves.append((draft, overwrite))
                return ConversationPersona.userPrefix + draft.name
            },
            apply: { _, _, name, force in applied.append((name, force)) },
            readVoices: { _, _ in [] }
        )
        #expect(!model.canSave)
        model.draft.name = "guide"
        model.draft.instructions = "Show the way."

        await model.commit(app: Self.app, session: session())

        #expect(saves.map(\.1) == [false])
        #expect(applied.map(\.0) == ["user_personalities/guide"])
        // A new personality is a switch, never a forced reload.
        #expect(applied.map(\.1) == [false])
        #expect(model.savedName == "user_personalities/guide")
    }

    /// The app reads a profile only when it applies it, so a change to the one in use
    /// needs `force`, which is the only thing `force` does.
    @Test("an edit reloads the personality only while the robot uses it", arguments: [true, false])
    func editsTheCurrentOne(stillCurrent: Bool) async throws {
        var overwrites: [Bool] = []
        var forces: [Bool] = []
        let guide = try Self.persona("user_personalities/garden_guide")
        let model = PersonaEditorModel(
            mode: .edit(guide),
            currentName: guide.name,
            drafts: nil,
            save: { _, _, _, overwrite in
                overwrites.append(overwrite)
                return guide.name
            },
            apply: { _, _, _, force in forces.append(force) },
            readCurrent: { _, _ in
                ConversationPersonalities(choices: [], current: stillCurrent ? guide.name : "default")
            },
            readVoices: { _, _ in [] }
        )
        #expect(!model.nameIsEditable)
        #expect(!model.canSave)
        model.draft.greeting = "Which plant today?"

        await model.commit(app: Self.app, session: session())

        #expect(overwrites == [true])
        #expect(forces == (stillCurrent ? [true] : []))
    }

    @Test("a change to a personality nobody uses applies nothing")
    func editsAnIdleOne() async throws {
        var applied = 0
        let quiz = try Self.persona("user_personalities/quiz_host")
        let model = PersonaEditorModel(
            mode: .edit(quiz),
            currentName: "user_personalities/garden_guide",
            drafts: nil,
            save: { _, _, _, _ in quiz.name },
            apply: { _, _, _, _ in applied += 1 },
            readVoices: { _, _ in [] }
        )
        #expect(!model.offersApplying)
        model.draft.instructions = "Ask two questions at a time."

        await model.commit(app: Self.app, session: session())

        #expect(applied == 0)
        #expect(model.savedName == quiz.name)
    }

    @Test("a copy of an app's personality takes a new name and can be saved as it is")
    func copiesABuiltInOne() {
        let noir = ConversationPersona(name: "noir_detective", instructions: "Solve the case.", toolsText: "dance\n")
        let model = PersonaEditorModel.preview(.copy(of: noir))

        #expect(model.draft.name == "noir_detective_copy")
        #expect(model.draft.instructions == noir.instructions)
        #expect(model.draft.toolsText == noir.toolsText)
        #expect(PersonaEditorModel.preview(.edit(noir)).draft.toolsText == nil)
        #expect(model.canSave)
    }

    @Test("a refusal keeps the editor open with the text in it")
    func refusalKeepsTheText() async {
        let model = PersonaEditorModel(
            mode: .create,
            drafts: nil,
            save: { _, _, _, _ in
                throw ConversationFailure.rejected(code: -32000, reason: .profileExists, message: "profile_exists")
            },
            apply: { _, _, _, _ in },
            readVoices: { _, _ in [] }
        )
        model.draft = ConversationPersonaDraft(name: "guide", instructions: "Show the way.")

        await model.commit(app: Self.app, session: session())

        #expect(model.savedName == nil)
        #expect(model.draft.name == "guide")
        #expect(model.failure == PersonaFailureCaption.sentence(for: .profileExists))
    }

    @Test("a new personality left unsaved is kept, and a saved one is not")
    func keepsTheDraft() async throws {
        let drafts = try store()
        let first = PersonaEditorModel(
            mode: .create,
            drafts: drafts,
            save: { _, _, draft, _ in ConversationPersona.userPrefix + draft.name },
            apply: { _, _, _, _ in },
            readVoices: { _, _ in [] }
        )
        first.draft.instructions = "Half a thought"
        first.leave()

        let second = PersonaEditorModel(
            mode: .create,
            drafts: drafts,
            save: { _, _, draft, _ in ConversationPersona.userPrefix + draft.name },
            apply: { _, _, _, _ in },
            readVoices: { _, _ in [] }
        )
        #expect(second.isRestoredDraft)
        #expect(second.draft.instructions == "Half a thought")
        second.draft.name = "thought"
        await second.commit(app: Self.app, session: session())
        second.leave()

        #expect(drafts.draft() == nil)
    }

    @Test("a voice the robot does not list stays a choice")
    func keepsAnUnlistedVoice() throws {
        let model = try PersonaEditorModel.preview(.edit(Self.persona("user_personalities/garden_guide")))
        model.voices = ["alloy"]

        #expect(model.voiceChoices == ["coral", "alloy"])
    }
}

extension PersonaModelTests {
    @Test("leaving during apply keeps the save and updates the list")
    func leavesDuringApply() async throws {
        let drafts = try store()
        let (saveGate, saved) = AsyncStream<Void>.makeStream()
        let (gate, signal) = AsyncStream<Void>.makeStream()
        let guide = ConversationPersona(name: "user_personalities/guide", instructions: "Show the way.")
        var saving = false
        var applying = false
        var notifications = 0
        let editor = PersonaEditorModel(
            mode: .create,
            drafts: drafts,
            save: { _, _, _, _ in
                saving = true
                for await _ in saveGate {}
                return guide.name
            },
            apply: { _, _, _, _ in
                applying = true
                for await _ in gate {}
            }
        )
        let list = PersonaListModel(
            read: { _, _ in ConversationPersonaCatalogue(personas: [guide], current: guide.name) },
            didChange: { notifications += 1 }
        )
        editor.draft = ConversationPersonaDraft(name: "guide", instructions: "Show the way.")
        let task = Task { await list.save(editor, app: Self.app, session: session()) }
        await waitUntil("the save request starts") { saving }
        #expect(editor.isSaving)
        #expect(!editor.canSave)
        saved.finish()
        await waitUntil("the robot starts to apply the personality") { applying }

        editor.leave()
        #expect(drafts.draft() == nil)
        #expect(editor.isSaving)
        #expect(!editor.canSave)
        signal.finish()
        await task.value

        #expect(list.userMade == [guide])
        #expect(list.catalogue?.current == guide.name)
        #expect(notifications == 1)
    }

    @Test("retry after an apply failure sends only the apply request")
    func retriesApply() async {
        var saves = 0
        var attempts = 0
        let editor = PersonaEditorModel(
            mode: .create,
            drafts: nil,
            save: { _, _, _, _ in
                saves += 1
                return "user_personalities/guide"
            },
            apply: { _, _, _, _ in
                attempts += 1
                if attempts == 1 {
                    throw ConversationFailure.timedOut
                }
            }
        )
        let list = PersonaListModel(read: { _, _ in Self.catalogue })
        editor.draft = ConversationPersonaDraft(name: "guide", instructions: "Show the way.")

        await list.save(editor, app: Self.app, session: session())
        #expect(list.failure != nil)
        await list.retry(app: Self.app, session: session())

        #expect(saves == 1)
        #expect(attempts == 2)
        #expect(list.failure == nil)
    }

    @Test("retry deletes the confirmed personality and keeps other rows busy until the list returns")
    func retriesDeletion() async throws {
        let quiz = try Self.persona("user_personalities/quiz_host")
        let other = ConversationPersona(name: "user_personalities/guide", instructions: "Show the way.")
        let (gate, signal) = AsyncStream<Void>.makeStream()
        var deleted: [String] = []
        var reading = false
        let list = PersonaListModel(
            read: { _, _ in
                if deleted.count == 2 {
                    reading = true
                    for await _ in gate {}
                    return ConversationPersonaCatalogue(personas: [other])
                }
                return ConversationPersonaCatalogue(personas: [quiz, other])
            },
            delete: { _, _, name in
                deleted.append(name)
                if deleted.count == 1 {
                    throw ConversationFailure.timedOut
                }
            }
        )
        await list.load(app: Self.app, session: session())
        await list.remove(quiz, app: Self.app, session: session())
        #expect(list.failure != nil)
        let task = Task { await list.retry(app: Self.app, session: session()) }
        await waitUntil("the list reads the robot after the deletion") { reading }
        #expect(!list.canDelete(other))
        signal.finish()
        await task.value

        #expect(deleted == [quiz.name, quiz.name])
        #expect(list.canDelete(other))
        #expect(list.failure == nil)
    }

    @Test("a voice lookup failure keeps the draft and clears after a successful retry")
    func retriesVoices() async {
        var attempts = 0
        let editor = PersonaEditorModel(mode: .create, drafts: nil, readVoices: { _, _ in
            attempts += 1
            if attempts == 1 {
                throw ConversationFailure.timedOut
            }
            return ["verse"]
        })
        editor.draft.voice = "coral"
        await editor.loadVoices(app: Self.app, session: session())
        #expect(editor.voiceFailure != nil)
        #expect(editor.voiceChoices == ["coral"])

        await editor.loadVoices(app: Self.app, session: session())
        #expect(editor.voiceFailure == nil)
        #expect(editor.voiceChoices == ["coral", "verse"])
    }
}

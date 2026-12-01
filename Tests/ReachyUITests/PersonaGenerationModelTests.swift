import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// Generate in the personality editor: the sign-in and the agreement come first,
/// the text fills the editor, and the avatar goes to whichever personality was saved.
@MainActor
@Suite("Persona generation model", .timeLimit(.minutes(1)))
struct PersonaGenerationModelTests {
    private static let app = RobotApp.preview(
        name: "reachy_mini_conversation_app",
        installed: true,
        customAppURL: "http://0.0.0.0:7860/"
    )

    private nonisolated static let png = Data([0x89, 0x50, 0x4E, 0x47])

    private func session() -> RobotSession {
        .preview(runningApp: RobotAppStatus(app: Self.app, state: .running))
    }

    /// What the Space's closures were asked, from whatever executor they ran on.
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var ideas: [String] = []
        private var voices: [[String]] = []
        private var draws: [String] = []

        var writes: [(idea: String, voices: [String])] {
            lock.withLock { Array(zip(ideas, voices)).map { (idea: $0.0, voices: $0.1) } }
        }

        var looks: [String] {
            lock.withLock { draws }
        }

        func wrote(_ idea: String, _ voices: [String]) {
            lock.withLock {
                ideas.append(idea)
                self.voices.append(voices)
            }
        }

        func drew(_ look: String) {
            lock.withLock { draws.append(look) }
        }
    }

    /// Holds a draw until the test lets it go, so the avatar lands where the test wants.
    private final class Gate: Sendable {
        private let stream: AsyncStream<Void>
        private let continuation: AsyncStream<Void>.Continuation

        init() {
            (stream, continuation) = AsyncStream.makeStream()
        }

        func wait() async {
            for await _ in stream {
                return
            }
        }

        func open() {
            continuation.yield()
            continuation.finish()
        }
    }

    @MainActor
    private final class Account {
        var signedIn: Bool

        init(signedIn: Bool) {
            self.signedIn = signedIn
        }
    }

    @MainActor
    private final class Kept {
        var names: [String] = []
        var pngs: [Data] = []
    }

    private nonisolated static let chef = GeneratedPersona(
        name: "Grumpy Chef",
        instructions: "## IDENTITY\nYou are a chef.",
        greeting: "Bonjour.",
        voice: "CORAL",
        look: "chef hat and apron"
    )

    private func model(
        account: Account = Account(signedIn: true),
        consent: PersonaGenerationConsent? = nil,
        consented: Bool = true,
        calls: Calls = Calls(),
        write: GeneratedPersona? = nil,
        writeError: (any Error)? = nil,
        writingGate: Gate? = nil,
        gate: Gate? = nil,
        drawError: (any Error)? = nil,
        kept: Kept = Kept()
    ) -> PersonaGenerationModel {
        let model = PersonaGenerationModel(
            signedIn: { account.signedIn },
            consent: consent,
            write: { idea, voices in
                calls.wrote(idea, voices)
                await writingGate?.wait()
                if let writeError {
                    throw writeError
                }
                return write ?? Self.chef
            },
            draw: { look, progress in
                calls.drew(look)
                progress(.queued(jobs: 3))
                await gate?.wait()
                if let drawError {
                    throw drawError
                }
                return Self.png
            },
            destination: { name, _ in
                { png in
                    kept.pngs.append(png)
                    kept.names.append(name)
                }
            }
        )
        if consented, consent == nil {
            model.agree()
        }
        return model
    }

    private func editor(
        _ generation: PersonaGenerationModel,
        taken: Set<String> = []
    ) -> PersonaEditorModel {
        PersonaEditorModel(
            mode: .create,
            generation: generation,
            takenNames: taken,
            drafts: nil,
            save: { _, _, draft, _ in ConversationPersona.userPrefix + draft.name },
            apply: { _, _, _, _ in },
            readVoices: { _, _ in ["alloy", "coral"] }
        )
    }

    // MARK: - Before anything is sent

    @Test("signed out, Generate leads to the sign-in and sends nothing")
    func signedOutLeadsToSignIn() async {
        let account = Account(signedIn: false)
        let calls = Calls()
        let generation = model(account: account, calls: calls)
        generation.idea = "a grumpy chef"

        #expect(!generation.isSignedIn)
        #expect(!generation.needsConsent)
        #expect(!generation.canGenerate)
        #expect(await generation.generate(voices: [], taken: []) == nil)
        #expect(calls.writes.isEmpty)

        account.signedIn = true
        #expect(generation.isSignedIn)
        #expect(generation.canGenerate)
    }

    @Test("nothing is sent before the reader agrees, and the agreement is kept")
    func consentGate() async throws {
        let defaults = try #require(UserDefaults(suiteName: "PersonaGenerationModelTests.\(UUID().uuidString)"))
        let consent = PersonaGenerationConsent(defaults: defaults)
        let calls = Calls()
        let generation = model(consent: consent, consented: false, calls: calls)
        generation.idea = "a grumpy chef"

        #expect(generation.needsConsent)
        #expect(!generation.canGenerate)
        #expect(await generation.generate(voices: [], taken: []) == nil)
        #expect(calls.writes.isEmpty)

        generation.agree()
        #expect(!generation.needsConsent)
        #expect(consent.isGiven)
        #expect(!model(consent: consent, consented: false).needsConsent)
    }

    @Test("an empty idea cannot be generated")
    func emptyIdea() {
        let generation = model()
        generation.idea = "   "
        #expect(!generation.canGenerate)
    }

    // MARK: - The text

    @Test("the personality fills the editor with a free name and the robot's spelling of the voice")
    func fillsTheEditor() async {
        let calls = Calls()
        let gate = Gate()
        let generation = model(calls: calls, gate: gate)
        let editor = editor(generation, taken: ["grumpy_chef"])
        await editor.loadVoices(app: Self.app, session: session())
        generation.idea = "  a grumpy chef  "

        await editor.generate()

        #expect(editor.draft == ConversationPersonaDraft(
            name: "grumpy_chef_2",
            instructions: "## IDENTITY\nYou are a chef.",
            greeting: "Bonjour.",
            voice: "coral"
        ))
        #expect(editor.nameIsValid)
        #expect(calls.writes.first?.idea == "a grumpy chef")
        #expect(calls.writes.first?.voices == ["alloy", "coral"])
        await waitUntil("the avatar starts") { calls.looks == ["chef hat and apron"] }
        gate.open()
    }

    @Test("a pending reply cannot save or replace a manual edit")
    func protectsTheDraftWhileWriting() async {
        let gate = Gate()
        let calls = Calls()
        let generation = model(calls: calls, writingGate: gate)
        generation.idea = "a pirate"
        let editor = editor(generation)
        editor.draft = .init(name: "chef", instructions: "Cook.")
        let writing = Task { await editor.generate() }
        await waitUntil("the text request starts") { !calls.writes.isEmpty }
        #expect(!editor.canSave)
        await editor.commit(app: Self.app, session: session())
        #expect(editor.savedName == nil)
        editor.draft.greeting = "Welcome."
        gate.open()
        await writing.value
        #expect(editor.draft == .init(name: "chef", instructions: "Cook.", greeting: "Welcome."))
        #expect(generation.avatar == .none)
        #expect(editor.canSave)
    }

    @Test("a personality with only instructions has no avatar to retry")
    func emptyAvatarPrompt() async {
        let calls = Calls()
        let generation = model(calls: calls, write: .init(name: "", instructions: "Cook."))
        let editor = editor(generation)
        generation.idea = "a chef"
        await editor.generate()
        #expect(editor.canSave)
        #expect(generation.avatar == .none)
        #expect(!generation.canRetryAvatar)
        generation.retryAvatar()
        #expect(calls.looks.isEmpty)
    }

    @Test("a failure keeps what the reader wrote, and says why")
    func failureKeepsTheDraft() async {
        let calls = Calls()
        let generation = model(calls: calls, writeError: StickerSpaceClient.Failure.busy)
        let editor = editor(generation)
        let written = ConversationPersonaDraft(name: "my_own", instructions: "Mine.", greeting: "Hi.")
        editor.draft = written
        generation.idea = "a grumpy chef"

        await editor.generate()

        #expect(editor.draft == written)
        #expect(generation.writing == .failed(PersonaGenerationCaption.sentence(for: .busy)))
        #expect(generation.avatar == .none)
        #expect(calls.looks.isEmpty)
    }

    @Test("a cancelled request reports nothing")
    func cancellationIsQuiet() async {
        let generation = model(writeError: CancellationError())
        generation.idea = "a grumpy chef"

        #expect(await generation.generate(voices: [], taken: []) == nil)
        #expect(generation.writing == .idle)
    }
}

// MARK: - The avatar

extension PersonaGenerationModelTests {
    @Test("the avatar follows the Space's queue while it is drawn")
    func showsTheQueue() async {
        let gate = Gate()
        let generation = model(gate: gate)
        generation.idea = "a grumpy chef"

        _ = await generation.generate(voices: [], taken: [])

        await waitUntil("the queue shows") { generation.avatar == .queued(jobs: 3) }
        gate.open()
        await waitUntil("the avatar lands") { generation.avatar == .ready(Self.png) }
    }

    @Test("an avatar that lands after the save goes to the saved personality")
    func keepsALateAvatar() async {
        let gate = Gate()
        let kept = Kept()
        let generation = model(gate: gate, kept: kept)
        let editor = editor(generation)
        generation.idea = "a grumpy chef"
        await editor.generate()

        await editor.commit(app: Self.app, session: session())
        #expect(editor.savedName == "user_personalities/grumpy_chef")
        #expect(kept.names.isEmpty)

        gate.open()
        await waitUntil("the avatar is kept") { !kept.names.isEmpty }
        #expect(kept.names == ["user_personalities/grumpy_chef"])
        #expect(kept.pngs == [Self.png])
    }

    @Test("an avatar already drawn is kept when the personality is saved")
    func keepsAReadyAvatar() async {
        let kept = Kept()
        let generation = model(kept: kept)
        let editor = editor(generation)
        generation.idea = "a grumpy chef"
        await editor.generate()
        await waitUntil("the avatar lands") { generation.avatar == .ready(Self.png) }
        #expect(kept.names.isEmpty)

        await editor.commit(app: Self.app, session: session())

        #expect(kept.names == ["user_personalities/grumpy_chef"])
    }

    @Test("an avatar that lands after the editor closed unsaved is kept for nobody")
    func dropsAnAbandonedAvatar() async {
        let gate = Gate()
        let kept = Kept()
        let generation = model(gate: gate, kept: kept)
        let editor = editor(generation)
        generation.idea = "a grumpy chef"
        await editor.generate()

        editor.leave()
        gate.open()

        await waitUntil("the avatar lands") { generation.avatar == .ready(Self.png) }
        #expect(kept.names.isEmpty)
    }

    @Test("Retry resumes an accepted job and submits a refused draw again", arguments: [true, false])
    func retriesABusyAvatar(accepted: Bool) async {
        let calls = Calls()
        let pending = StickerSpaceClient.PendingAvatar(failure: .busy) { _ in Self.png }
        let error: any Error = accepted ? pending : StickerSpaceClient.Failure.busy
        let generation = model(calls: calls, drawError: error)
        generation.idea = "a grumpy chef"
        _ = await generation.generate(voices: [], taken: [])
        await waitUntil("the Space reads as busy") { generation.avatar == .busy }
        #expect(generation.canRetryAvatar)

        generation.retryAvatar()

        if accepted {
            await waitUntil("the accepted job finishes") { generation.avatar == .ready(Self.png) }
            #expect(calls.looks == ["chef hat and apron"])
        } else {
            await waitUntil("the second draw") { calls.looks.count == 2 }
            #expect(calls.looks == ["chef hat and apron", "chef hat and apron"])
        }
    }

    @Test("a refused avatar says why in this app's words")
    func refusedAvatar() async {
        let generation = model(drawError: StickerSpaceClient.Failure.jobFailed("flagged"))
        generation.idea = "a grumpy chef"
        _ = await generation.generate(voices: [], taken: [])

        await waitUntil("the refusal shows") {
            generation.avatar == .failed(PersonaGenerationCaption.sentence(for: .jobFailed(nil)))
        }
    }

    @Test("only a new personality offers Generate")
    func onlyNewPersonalities() {
        let persona = ConversationPersona(name: "user_personalities/guide", instructions: "Guide.")
        let edit = PersonaEditorModel(mode: .edit(persona), generation: model(), drafts: nil)
        let copy = PersonaEditorModel(mode: .copy(of: persona), generation: model(), drafts: nil)

        #expect(edit.generation == nil)
        #expect(copy.generation == nil)
    }
}

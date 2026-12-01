import Foundation
import ReachyKit

/// Writes a new personality from a short idea and draws its avatar, through
/// Pollen's Space (`StickerSpaceClient`).
///
/// **It asks for a Hugging Face sign-in and sends no token.** The Space reads none
/// on any route, so the account's token, which can write and delete the reader's
/// repositories, stays on this device. The sign-in is Pollen's own condition: the
/// Space spends Pollen's credits "for every signed-in user", and Pollen's app asks
/// for one before it offers the feature.
///
/// **The text and the avatar are two steps with two lives.** The text takes seconds
/// and fills the editor; the avatar takes about a minute and may land after the
/// editor saved, or after it closed. So the draw runs in a task of its own that
/// holds this model until the Space answers or gives up, and the avatar goes to
/// whichever personality was saved by then (``saved(as:robot:)``). An avatar that lands
/// for nobody is dropped; the Space's gallery copy is gone either way, because the
/// client discards it as soon as the image is on this device.
///
/// A failure changes nothing in the editor: the manual draft stays as it was.
@MainActor
@Observable
final class PersonaGenerationModel {
    enum Writing: Equatable {
        case idle
        case writing
        case failed(String)
    }

    enum Avatar: Equatable {
        case none
        case queued(jobs: Int)
        case drawing
        case ready(Data)
        /// The Space is overloaded or not answering. Worth another try in a minute.
        case busy
        case failed(String)

        var isInProgress: Bool {
            switch self {
            case .queued, .drawing: true
            default: false
            }
        }
    }

    typealias Write = @Sendable (String, [String]) async throws -> GeneratedPersona
    typealias Draw = @Sendable (String, @escaping @Sendable (AvatarProgress) -> Void) async throws -> Data
    typealias Keep = @MainActor (Data) async -> Void
    typealias Destination = @MainActor (String, String?) -> Keep

    var idea = ""
    private(set) var writing: Writing = .idle
    private(set) var avatar: Avatar = .none
    private(set) var hasConsented: Bool

    private let signedIn: @MainActor () -> Bool
    private let consent: PersonaGenerationConsent?
    private let write: Write
    private let draw: Draw
    private let destination: Destination
    /// Counts draws, so the answer to a draw a newer one replaced is dropped.
    private var drawCount = 0
    private var look: String?
    private var keep: Keep?
    private var pending: StickerSpaceClient.PendingAvatar?
    private var isAbandoned = false

    init(
        signedIn: @escaping @MainActor () -> Bool,
        consent: PersonaGenerationConsent?,
        write: @escaping Write,
        draw: @escaping Draw,
        destination: @escaping Destination
    ) {
        self.signedIn = signedIn
        self.consent = consent
        self.write = write
        self.draw = draw
        self.destination = destination
        hasConsented = consent?.isGiven ?? false
    }

    /// The production wiring: Pollen's Space, and the agreement on this device.
    convenience init(
        signedIn: @escaping @MainActor () -> Bool,
        client: StickerSpaceClient = StickerSpaceClient(),
        consent: PersonaGenerationConsent? = PersonaGenerationConsent(),
        destination: @escaping Destination
    ) {
        self.init(
            signedIn: signedIn,
            consent: consent,
            write: { try await client.writePersona(idea: $0, voices: $1) },
            draw: { try await client.drawAvatar(look: $0, progress: $1) },
            destination: destination
        )
    }

    /// Read through a closure so a view that asks follows the account: the sign-in
    /// sheet returns and the section changes without anything telling it to.
    var isSignedIn: Bool {
        signedIn()
    }

    var needsConsent: Bool {
        isSignedIn && !hasConsented
    }

    var canGenerate: Bool {
        isSignedIn && hasConsented && writing != .writing
            && !idea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canRetryAvatar: Bool {
        look != nil && !avatar.isInProgress
    }

    func agree() {
        consent?.give()
        hasConsented = true
    }

    /// Writes a personality from the idea and starts its avatar. Nil on a failure,
    /// which leaves the editor's draft alone, and once the editor has closed.
    func generate(
        voices: [String],
        taken: Set<String>,
        accept: (ConversationPersonaDraft) -> Bool = { _ in true }
    ) async -> ConversationPersonaDraft? {
        guard canGenerate else { return nil }
        let idea = idea.trimmingCharacters(in: .whitespacesAndNewlines)
        writing = .writing
        let persona: GeneratedPersona
        do {
            persona = try await write(idea, voices)
        } catch {
            writing = PersonaGenerationCaption.message(for: error).map(Writing.failed) ?? .idle
            return nil
        }
        writing = .idle
        let draft = persona.draft(voices: voices, taken: taken, idea: idea)
        guard !isAbandoned, accept(draft) else { return nil }
        pending = nil
        startAvatar(look: persona.avatarPrompt)
        return draft
    }

    func retryAvatar() {
        guard canRetryAvatar, let look else { return }
        startAvatar(look: look)
    }

    /// The editor saved the personality under this identifier. An avatar already
    /// here is kept now, and one still being drawn is kept when it lands.
    func saved(as name: String, robot: String?) async {
        let keep = destination(name, robot)
        self.keep = keep
        if case let .ready(png) = avatar {
            await keep(png)
        }
    }

    /// The editor closed without a save. A personality still being written is not
    /// started, and an avatar that lands later is kept for nobody.
    func abandon() {
        guard keep == nil else { return }
        isAbandoned = true
    }

    // MARK: - The avatar

    private func startAvatar(look: String) {
        drawCount += 1
        let count = drawCount
        guard !look.isEmpty else {
            self.look = nil
            avatar = .none
            return
        }
        self.look = look
        avatar = .drawing
        let draw = draw
        let pending = pending
        // Unstructured and holding `self`: the draw outlives the editor on purpose.
        Task {
            do {
                let progress: @Sendable (AvatarProgress) -> Void = { progress in
                    Task { @MainActor in self.note(progress, draw: count) }
                }
                let png = if let pending {
                    try await pending.resume(progress)
                } else {
                    try await draw(look, progress)
                }
                await landed(png, draw: count)
            } catch {
                failed(error, draw: count)
            }
        }
    }

    /// Progress arrives through a hop to the main actor, so it can be behind the
    /// answer; it never moves an avatar that already landed.
    private func note(_ progress: AvatarProgress, draw count: Int) {
        guard count == drawCount, avatar.isInProgress else { return }
        switch progress {
        case let .queued(jobs): avatar = .queued(jobs: jobs)
        case .drawing: avatar = .drawing
        }
    }

    private func landed(_ png: Data, draw count: Int) async {
        guard count == drawCount else { return }
        avatar = .ready(png)
        pending = nil
        if let keep {
            await keep(png)
        }
    }

    private func failed(_ error: any Error, draw count: Int) {
        guard count == drawCount else { return }
        pending = error as? StickerSpaceClient.PendingAvatar
        let cause: any Error = pending?.failure ?? error
        if (cause as? StickerSpaceClient.Failure) == .busy {
            avatar = .busy
            return
        }
        avatar = PersonaGenerationCaption.message(for: cause).map(Avatar.failed) ?? .none
    }
}

#if DEBUG
    extension PersonaGenerationModel {
        /// A section parked in one state, with a Space that never answers.
        static func preview(
            signedIn: Bool = true,
            consented: Bool = true,
            idea: String = "",
            writing: Writing = .idle,
            avatar: Avatar = .none
        ) -> PersonaGenerationModel {
            let model = PersonaGenerationModel(
                signedIn: { signedIn },
                consent: nil,
                write: { _, _ in try await Task.sleep(for: .seconds(3600)); throw CancellationError() },
                draw: { _, _ in try await Task.sleep(for: .seconds(3600)); throw CancellationError() },
                destination: { _, _ in { _ in } }
            )
            model.hasConsented = consented
            model.idea = idea
            model.writing = writing
            model.avatar = avatar
            if avatar != .none {
                // What a draw that got this far was asked for, so a busy one offers Try again.
                model.look = "chef hat and apron"
            }
            return model
        }
    }
#endif

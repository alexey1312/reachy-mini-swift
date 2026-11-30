import Foundation
import ReachyKit

/// The personalities on the robot, for the screen that lists them and deletes one.
///
/// The robot owns the list, so every change reads it again from the robot.
/// No edit waits on this device for a robot that is away: a change that the robot
/// did not take is reported, and the reader makes it again.
///
/// The one thing kept here is the avatars Pollen's Space drew, by personality
/// (`PersonaAvatarStore`). They follow the list: read after it, removed with a
/// delete, and pruned when the robot no longer has their personality.
@MainActor
@Observable
final class PersonaListModel {
    typealias Read = @MainActor (RobotSession, RobotApp) async throws -> ConversationPersonaCatalogue
    typealias Delete = @MainActor (RobotSession, RobotApp, String) async throws -> Void

    var catalogue: ConversationPersonaCatalogue?
    /// The app answered `-32601`: a build without `personalities.all`.
    var isUnsupported = false
    var failure: String?
    var isBusy = false
    /// The PNG of each personality this device has an avatar for, by its identifier.
    private(set) var avatars: [String: Data] = [:]

    private enum Retry {
        case read
        case apply(PersonaEditorModel)
        case delete(ConversationPersona)
    }

    private var failedAction = Retry.read
    private let didChange: @MainActor () async -> Void
    let read: Read
    let delete: Delete
    /// Nil by default, for the reason `RobotSession.catalogues` is: a file system has
    /// no suites, so a real default would have every parallel test share one directory.
    private let avatarStore: PersonaAvatarStore?
    /// The robot the avatars belong to, from the last read.
    private var robot: String?

    init(
        read: @escaping Read = { try await $0.conversationPersonas(for: $1) },
        delete: @escaping Delete = { try await $0.deleteConversationPersona(named: $2, for: $1) },
        avatarStore: PersonaAvatarStore? = nil,
        didChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.didChange = didChange
        self.read = read
        self.delete = delete
        self.avatarStore = avatarStore
    }

    /// The ones a person wrote, which can be changed and deleted.
    var userMade: [ConversationPersona] {
        catalogue?.personas.filter(\.isUserMade) ?? []
    }

    /// The ones that ship with the app. A change to one is saved as a copy.
    var builtIn: [ConversationPersona] {
        catalogue?.personas.filter { !$0.isUserMade } ?? []
    }

    var isLocked: Bool {
        catalogue?.isLocked == true
    }

    /// Whether the screen still waits for its first answer.
    var isLoading: Bool {
        catalogue == nil && !isUnsupported && failure == nil
    }

    func canDelete(_ persona: ConversationPersona) -> Bool {
        guard !isBusy, let catalogue, !catalogue.isLocked, persona.isUserMade else { return false }
        return !catalogue.isInUse(persona)
    }

    func load(app: RobotApp, session: RobotSession) async {
        guard catalogue == nil, !isUnsupported else { return }
        await refresh(app: app, session: session)
    }

    private func refresh(app: RobotApp, session: RobotSession) async {
        failedAction = .read
        do {
            let fresh = try await read(session, app)
            catalogue = fresh
            failure = nil
            await loadAvatars(for: fresh, robot: session.connectedIdentity?.deduplicationKey)
        } catch ConversationFailure.methodNotFound {
            isUnsupported = true
        } catch {
            failure = PersonaFailureCaption.message(for: error) ?? failure
        }
    }

    func remove(_ persona: ConversationPersona, app: RobotApp, session: RobotSession) async {
        guard canDelete(persona) else { return }
        isBusy = true
        defer { isBusy = false }
        failure = nil
        do {
            try await delete(session, app, persona.name)
        } catch {
            failure = PersonaFailureCaption.message(for: error) ?? failure
            failedAction = .delete(persona)
            return
        }
        avatars[persona.name] = nil
        if let robot {
            await avatarStore?.remove(robot: robot, persona: persona.name)
        }
        await refresh(app: app, session: session)
        await didChange()
    }

    /// Saves through the editor, then reads the robot again. The list does both,
    /// because the editor can close before the apply ends.
    func save(_ editor: PersonaEditorModel, app: RobotApp, session: RobotSession) async {
        guard !isBusy, editor.canSave else { return }
        isBusy = true
        defer { isBusy = false }
        await editor.commit(app: app, session: session)
        guard editor.savedName != nil else { return }
        await refresh(app: app, session: session)
        if let applyFailure = editor.failure {
            failure = applyFailure
            failedAction = .apply(editor)
        }
        await didChange()
    }

    /// Repeats what failed: the read, the apply after a save, or the deletion.
    func retry(app: RobotApp, session: RobotSession) async {
        guard !isBusy else { return }
        switch failedAction {
        case .read:
            isBusy = true
            defer { isBusy = false }
            await refresh(app: app, session: session)
        case let .delete(persona):
            await remove(persona, app: app, session: session)
        case let .apply(editor):
            isBusy = true
            defer { isBusy = false }
            do {
                try await editor.applySaved(app: app, session: session)
            } catch {
                failure = PersonaFailureCaption.message(for: error) ?? failure
                return
            }
            await refresh(app: app, session: session)
            await didChange()
        }
    }

    /// Keeps an avatar that Pollen's Space drew for a personality just saved.
    /// Shown at once, and kept on this device when the robot is known.
    func adoptAvatar(_ png: Data, named name: String) async {
        avatars[name] = png
        guard let avatarStore, let robot else { return }
        await avatarStore.keep(png, robot: robot, persona: name)
    }

    /// Reads the avatars of the reader's own personalities, and forgets those of
    /// personalities the robot no longer has.
    private func loadAvatars(for catalogue: ConversationPersonaCatalogue, robot: String?) async {
        self.robot = robot
        guard let avatarStore, let robot else { return }
        let names = catalogue.personas.filter(\.isUserMade).map(\.name)
        await avatarStore.prune(robot: robot, keeping: Set(names))
        let stored = await avatarStore.avatars(robot: robot, personas: names)
        // An avatar adopted while the read was in flight is newer than the disk.
        avatars = stored.merging(avatars.filter { names.contains($0.key) }) { _, adopted in adopted }
    }
}

#if DEBUG
    extension PersonaListModel {
        static func preview(
            _ catalogue: ConversationPersonaCatalogue? = .preview,
            isUnsupported: Bool = false,
            failure: String? = nil,
            avatars: [String: Data] = [:]
        ) -> PersonaListModel {
            let model = PersonaListModel(read: { _, _ in .preview }, delete: { _, _, _ in })
            model.catalogue = catalogue
            model.isUnsupported = isUnsupported
            model.failure = failure
            model.avatars = avatars
            return model
        }
    }
#endif

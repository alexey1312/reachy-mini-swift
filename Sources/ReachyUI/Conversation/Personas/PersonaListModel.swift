import Foundation
import ReachyKit

/// The personalities on the robot, for the screen that lists them and deletes one.
///
/// The robot owns the list, so every change reads it again from the robot.
/// No edit waits on this device for a robot that is away: a change that the robot
/// did not take is reported, and the reader makes it again.
///
/// The one thing kept here is the avatars Pollen's Space drew, by personality
/// (`PersonaAvatarStore`). A confirmed deletion also removes the local avatar.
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
    func avatar(named name: String) -> Data? {
        guard let robot else { return nil }
        return avatarLibrary.image(robot: robot, name: name)
    }

    private enum Retry {
        case read
        case apply(PersonaEditorModel)
        case delete(ConversationPersona)
    }

    private var failedAction = Retry.read
    private let didChange: @MainActor () async -> Void
    let read: Read
    let delete: Delete
    let avatarLibrary: PersonaListAvatars
    /// The robot the avatars belong to, from the last read.
    private var robot: String?

    init(
        read: @escaping Read = { try await $0.conversationPersonas(for: $1) },
        delete: @escaping Delete = { try await $0.deleteConversationPersona(named: $2, for: $1) },
        avatarLibrary: PersonaListAvatars = PersonaListAvatars(),
        didChange: @escaping @MainActor () async -> Void = {}
    ) {
        self.didChange = didChange
        self.read = read
        self.delete = delete
        self.avatarLibrary = avatarLibrary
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
        guard robot != session.connectedRobotID || (catalogue == nil && !isUnsupported) else { return }
        await refresh(app: app, session: session)
    }

    private func refresh(app: RobotApp, session: RobotSession) async {
        failedAction = .read
        let robot = session.connectedRobotID
        if self.robot != robot {
            self.robot = robot
            catalogue = nil
            failure = nil
            isUnsupported = false
        }
        do {
            let fresh = try await read(session, app)
            guard session.connectedRobotID == robot else { return }
            catalogue = fresh
            failure = nil
            if let robot {
                await avatarLibrary.load(robot: robot, names: userMade.map(\.name))
            }
        } catch ConversationFailure.methodNotFound {
            guard session.connectedRobotID == robot else { return }
            isUnsupported = true
        } catch {
            guard session.connectedRobotID == robot else { return }
            failure = PersonaFailureCaption.message(for: error) ?? failure
        }
    }

    func remove(_ persona: ConversationPersona, app: RobotApp, session: RobotSession) async {
        let robot = session.connectedRobotID
        guard self.robot == robot, canDelete(persona) else { return }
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
        if let robot {
            await avatarLibrary.remove(robot: robot, name: persona.name)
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
            model.robot = "preview"
            for (name, png) in avatars {
                model.avatarLibrary.entry(robot: "preview", name: name).png = png
            }
            return model
        }
    }
#endif

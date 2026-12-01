import Foundation
@testable import ReachyKit
@testable import ReachyUI
import Testing

/// The avatars beside the list's rows: kept with their robot and their personality.
extension PersonaModelTests {
    @Test("a reply from the previous robot cannot replace the list")
    func dropsPreviousRobotReply() async {
        let second = RobotIdentity(hardwareID: "second")
        let model = PersonaListModel(read: { session, _ in
            session.phase = .connected(second)
            return Self.catalogue
        })
        await model.load(app: Self.app, session: session())
        #expect(model.catalogue == nil)
    }

    @Test("a hidden personality keeps its stored avatar")
    func keepsHiddenAvatar() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PersonaAvatarStore(root: root)
        let session = session()
        let robot = try #require(session.connectedRobotID)
        let quiz = try Self.persona("user_personalities/quiz_host")
        let png = Data([1])
        await store.keep(png, robot: robot, persona: quiz.name)
        let hiding = PersonaListModel(
            read: { _, _ in ConversationPersonaCatalogue(personas: []) },
            avatarLibrary: PersonaListAvatars(store: store)
        )
        await hiding.load(app: Self.app, session: session)
        #expect(await store.avatar(robot: robot, persona: quiz.name) == png)
        let showing = PersonaListModel(
            read: { _, _ in Self.catalogue },
            avatarLibrary: PersonaListAvatars(store: store)
        )
        await showing.load(app: Self.app, session: session)
        #expect(showing.avatar(named: quiz.name) == png)
    }

    @Test("a reopened list sees a late avatar and deletion rejects the old draw")
    func followsSavedAvatarAcrossLists() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PersonaAvatarStore(root: root)
        let library = PersonaListAvatars(store: store)
        let session = session()
        let robot = try #require(session.connectedRobotID)
        let quiz = try Self.persona("user_personalities/quiz_host")
        let original = PersonaListModel(read: { _, _ in Self.catalogue }, avatarLibrary: library)
        await original.load(app: Self.app, session: session)
        let keep = original.avatarLibrary.destination(name: quiz.name, robot: robot)
        let reopened = PersonaListModel(
            read: { _, _ in Self.catalogue },
            delete: { _, _, _ in },
            avatarLibrary: library
        )
        await reopened.load(app: Self.app, session: session)
        let png = Data([1])
        await keep(png)
        #expect(reopened.avatar(named: quiz.name) == png)

        let late = original.avatarLibrary.destination(name: quiz.name, robot: robot)
        await reopened.remove(quiz, app: Self.app, session: session)
        let replacement = reopened.avatarLibrary.destination(name: quiz.name, robot: robot)
        await late(Data([2]))
        #expect(reopened.avatar(named: quiz.name) == nil)
        #expect(await store.avatar(robot: robot, persona: quiz.name) == nil)
        await replacement(png)
        #expect(await store.avatar(robot: robot, persona: quiz.name) == png)
    }
}

import Foundation
import ReachyKit

/// Runs ``TalkSkills`` against the robot: it makes the calls and hands back the answers.
///
/// A call that started goes on when the screen closes, so a switch that moved reaches the robot.
@MainActor
@Observable
final class TalkSkillsModel {
    typealias ReadAccess = @MainActor (RobotSession, RobotApp, String?) async throws -> ConversationToolAccess
    typealias Change = @MainActor (RobotSession, RobotApp, String, [String: Bool]) async throws
        -> ConversationToolAccess
    typealias Reset = @MainActor (RobotSession, RobotApp, String) async throws -> ConversationToolAccess
    typealias ReadSources = @MainActor (RobotSession, RobotApp) async throws -> ConversationToolSources
    typealias Add = @MainActor (RobotSession, RobotApp, ConversationToolSourceRequest, Bool) async throws
        -> ConversationToolSources
    typealias Remove = @MainActor (RobotSession, RobotApp, String) async throws -> ConversationToolSources
    typealias AskServers = @MainActor (RobotSession, RobotApp) async throws -> Bool

    struct Seams {
        var readAccess: ReadAccess = { try await $0.conversationToolAccess(for: $2, in: $1) }
        var change: Change = { try await $0.changeConversationTools($3, for: $2, in: $1) }
        var reset: Reset = { try await $0.resetConversationTools(for: $2, in: $1) }
        var readSources: ReadSources = { try await $0.conversationToolSources(in: $1) }
        var add: Add = { try await $0.addConversationToolSource($2, allowsPlainLink: $3, in: $1) }
        var remove: Remove = { try await $0.removeConversationToolSource(named: $2, in: $1) }
        var askServers: AskServers = { try await $0.conversationTakesToolServers(in: $1) }
    }

    /// How an install ended, for the form that asked for it.
    enum Added: Equatable {
        case added
        /// The token may go out only in plain text, and the owner has to agree first.
        case needsPlainLink
        case failed(String)
    }

    private(set) var state: TalkSkills
    private let seams: Seams
    private var robot: String?
    private var hasLoaded = false

    init(seams: Seams = Seams(), state: TalkSkills = TalkSkills()) {
        self.seams = seams
        self.state = state
    }

    /// Reads everything again. Another robot starts from nothing.
    func load(app: RobotApp, session: RobotSession) async {
        if hasLoaded, robot != session.connectedRobotID {
            state.startOver()
        }
        hasLoaded = true
        robot = session.connectedRobotID
        await send(.load, app: app, session: session)
    }

    func send(_ event: TalkSkills.Event, app: RobotApp, session: RobotSession) async {
        await run(state.update(event), app: app, session: session)
    }

    /// Installs a source. The request goes from here to the call and to no property, and
    /// the form drops its token as soon as this returns.
    func add(
        _ request: ConversationToolSourceRequest,
        allowsPlainLink: Bool,
        app: RobotApp,
        session: RobotSession
    ) async -> Added {
        let wasInstalled = state.sources?.contains(request.name) == true
        let effects = state.update(.install(name: request.name))
        guard case let .write(id, _)? = effects.first else {
            return .failed(String(localized: .reachy("Wait until the last change is done.")))
        }
        var needsPlainLink = false
        let result = await answer {
            do {
                return try await self.seams.add(session, app, request, allowsPlainLink)
            } catch ConversationToolError.noEncryptedLink {
                needsPlainLink = true
                throw ConversationToolError.noEncryptedLink
            }
        }
        await send(.sourcesWritten(id, result), app: app, session: session)
        if needsPlainLink {
            return .needsPlainLink
        }
        switch result {
        case .success:
            return .added
        case .failure(.unanswered) where !wasInstalled && state.sources?.contains(request.name) == true:
            // The answer was lost, and the list shows that the install was not.
            return .added
        case let .failure(failure):
            return .failed(failure.message ?? SkillFailureCaption.unanswered)
        }
    }

    // MARK: -

    private func run(_ effects: [TalkSkills.Effect], app: RobotApp, session: RobotSession) async {
        await withTaskGroup(of: Void.self) { group in
            for effect in effects {
                group.addTask { await self.run(effect, app: app, session: session) }
            }
        }
    }

    private func run(_ effect: TalkSkills.Effect, app: RobotApp, session: RobotSession) async {
        let event: TalkSkills.Event = switch effect {
        case let .readAccess(id, profile):
            await .accessRead(id, answer { try await self.seams.readAccess(session, app, profile) })
        case let .readSources(id):
            await .sourcesRead(id, answer { try await self.seams.readSources(session, app) })
        case .askServers:
            // A failure says nothing, and the install asks again before it sends a token.
            await .serversAsked(try? seams.askServers(session, app))
        case let .write(id, .save(profile, changes)):
            await .accessWritten(id, answer { try await self.seams.change(session, app, profile, changes) })
        case let .write(id, .reset(profile)):
            await .accessWritten(id, answer { try await self.seams.reset(session, app, profile) })
        case let .write(id, .remove(name)):
            await .sourcesWritten(id, answer { try await self.seams.remove(session, app, name) })
        case let .write(id, .install):
            // `add` makes this call itself, because only it has the request.
            .sourcesWritten(id, .failure(.refused("")))
        }
        await send(event, app: app, session: session)
    }

    private func answer<Value>(_ call: () async throws -> Value) async -> Result<Value, TalkSkills.Failure> {
        do {
            return try await .success(call())
        } catch {
            return .failure(SkillFailureCaption.failure(for: error))
        }
    }
}

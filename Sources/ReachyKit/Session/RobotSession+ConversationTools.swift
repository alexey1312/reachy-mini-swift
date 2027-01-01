import Foundation

/// A conversation channel that is open for one call, over an encrypted link.
public struct EncryptedConversation {
    let channel: any ConversationChannel
    let close: @MainActor () -> Void

    public init(client: any ConversationClient, close: @escaping @MainActor () -> Void) throws {
        channel = try client.makeConversation(port: nil)
        self.close = close
    }
}

/// A closure the UI supplies, for the reason ``FirstRunServices/openLANChannel`` gives: the
/// peer connection is `ReachyMedia`. Nil when no encrypted link opened in time.
public typealias OpenEncryptedConversation = @MainActor (RobotAddress) async -> EncryptedConversation?

/// How a server's token gets from this device to the robot.
public enum ConversationTokenRoute: Hashable, Sendable {
    /// The relay session's data channel, or an app on this same machine.
    case encrypted
    /// The LAN. The app's own socket there is plain `ws://`, so the token goes over the
    /// robot's WebRTC data channel (DTLS), opened for that one call. The signaling that sets
    /// it up is plain, so this stops a listener and not a machine that rewrites the traffic.
    case encryptedOnDemand
    /// The LAN with no such link: a daemon before 1.10.0, whose channel carries no app calls.
    case plain
}

public enum ConversationToolError: Error, Equatable, Sendable {
    /// The app is older than 1.3.1 and takes no server addresses. Nothing was sent.
    case serversUnsupported
    /// No encrypted link opened, and the owner has not agreed to a plain one. Nothing was sent.
    case noEncryptedLink
}

/// The tools of the conversation app, and where they come from.
public extension RobotSession {
    func conversationToolAccess(for profile: String?, in app: RobotApp) async throws -> ConversationToolAccess {
        try await withConversation(for: app) { try await $0.toolAccess(for: profile) }
    }

    /// Turns tools on and off in one personality.
    ///
    /// The app takes the whole list, so the list is read first: a change that the app's own
    /// page made since the screen opened stays.
    @discardableResult
    func changeConversationTools(
        _ changes: [String: Bool],
        for profile: String,
        in app: RobotApp
    ) async throws -> ConversationToolAccess {
        try await withConversation(for: app) { channel in
            let current = try await channel.toolAccess(for: profile)
            return try await channel.saveTools(current.enabled(applying: changes), for: profile)
        }
    }

    @discardableResult
    func resetConversationTools(for profile: String, in app: RobotApp) async throws -> ConversationToolAccess {
        try await withConversation(for: app) { try await $0.resetTools(for: profile) }
    }

    func conversationToolSources(in app: RobotApp) async throws -> ConversationToolSources {
        try await withConversation(for: app) { try await $0.toolSources() }
    }

    @discardableResult
    func removeConversationToolSource(named name: String, in app: RobotApp) async throws -> ConversationToolSources {
        try await withConversation(for: app) { try await $0.removeToolSource(named: name) }
    }

    /// Whether the app takes the address of an MCP server (1.3.1 and later).
    func conversationTakesToolServers(in app: RobotApp) async throws -> Bool {
        try await withConversation(for: app) { try await Self.takesToolServers($0) }
    }

    var conversationTokenRoute: ConversationTokenRoute {
        guard let address else { return .encrypted }
        if LocalHost.isLoopback(LocalHost.bare(address.host)) {
            return .encrypted
        }
        return openEncryptedConversation == nil || predatesRelayCommands ? .plain : .encryptedOnDemand
    }

    /// Installs a source, or reads its tools again.
    ///
    /// A secret goes out only after the app said that it takes servers, and over an encrypted
    /// link unless `allowsPlainLink`. What the app answers is redacted here, before any screen
    /// or log can have it: the app quotes an address it refuses.
    @discardableResult
    func addConversationToolSource(
        _ request: ConversationToolSourceRequest,
        allowsPlainLink: Bool = false,
        in app: RobotApp
    ) async throws -> ConversationToolSources {
        let robot = connectedRobotID
        do {
            guard case .server = request else {
                return try await withConversation(for: app) { try await $0.addToolSource(request) }
            }
            guard try await conversationTakesToolServers(in: app) else {
                throw ConversationToolError.serversUnsupported
            }
            // The session can move to another robot during a wait, and a secret is for one robot.
            guard connectedRobotID == robot else { throw ConversationFailure.unreachable }
            guard request.holdsSecret, conversationTokenRoute != .encrypted else {
                return try await withConversation(for: app) { try await $0.addToolSource(request) }
            }
            if conversationTokenRoute == .encryptedOnDemand, let address,
               let encrypted = await openEncryptedConversation?(address)
            {
                defer { encrypted.close() }
                guard connectedRobotID == robot else { throw ConversationFailure.unreachable }
                return try await encrypted.channel.addToolSource(request)
            }
            guard allowsPlainLink else { throw ConversationToolError.noEncryptedLink }
            guard connectedRobotID == robot else { throw ConversationFailure.unreachable }
            return try await withConversation(for: app) { try await $0.addToolSource(request) }
        } catch let failure as ConversationFailure {
            throw failure.redacted(hiding: request.token)
        }
    }
}

extension RobotSession {
    /// No app can have this server: `.invalid` is reserved (RFC 2606).
    static let absentServer = "https://hey-reachy.invalid/mcp"

    /// The app reports no version, so the question is a removal of a server that cannot be
    /// there. App 1.3.1 reads the address and answers that it is not installed. An older app
    /// refuses an address as such. Neither writes anything.
    static func takesToolServers(_ channel: any ConversationChannel) async throws -> Bool {
        do {
            _ = try await channel.removeToolSource(named: absentServer)
            return true
        } catch let failure as ConversationFailure {
            switch failure.reason {
            case .toolSourceNotInstalled: return true
            case .invalidToolSource: return false
            default: throw failure
            }
        }
    }
}

extension ConversationFailure {
    /// The same failure with nothing secret in its words.
    func redacted(hiding token: ConversationServerToken?) -> ConversationFailure {
        guard case let .rejected(code, reason, message) = self else { return self }
        var words = ConversationServerAddress.redacting(message)
        if let token {
            words = words.replacingOccurrences(of: token.value, with: token.description)
        }
        return .rejected(code: code, reason: reason, message: words)
    }
}

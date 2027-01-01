import Foundation
import ReachyDesign
import ReachyKit

/// The form that adds a Hugging Face Space or an MCP server.
///
/// **The token lives in this object and in the one call, and nowhere else.** It is cleared
/// after the call and when the form closes, no preview and no error carries it, and a
/// mirror or a description of this object does not show it.
@MainActor
@Observable
final class AddSkillModel {
    enum Kind: Hashable {
        case server
        case space
    }

    var kind: Kind
    var space = ""
    var address = "" {
        // An agreement is about one address, so a new address asks again.
        didSet {
            guard address != oldValue else { return }
            agreesToPlainHTTP = false
        }
    }

    var alias: String
    var token = ""
    /// The robot may send the token to the server over plain HTTP.
    var agreesToPlainHTTP = false
    /// This device may send the token to the robot over the plain local network.
    var agreesToPlainLink = false
    /// The reader left the field, so a wrong value is a mistake and not a half-typed one.
    var hasLeftField = false

    private(set) var isAdding = false
    private(set) var failure: String?
    /// The encrypted link did not open, so the form asks for `agreesToPlainLink`.
    private(set) var needsPlainLink = false
    /// The name of a server to read again. The robot does not tell its address.
    let refreshing: String?

    init(kind: Kind = .server, refreshing: String? = nil) {
        self.kind = kind
        self.refreshing = refreshing
        alias = refreshing ?? ""
    }

    /// The usual address of Home Assistant. `/assist` serves only what the owner exposed.
    static let homeAssistantAddress = "http://homeassistant.local:8123/api/mcp/assist"

    func fillInHomeAssistant() {
        kind = .server
        address = Self.homeAssistantAddress
        alias = "home"
    }

    // MARK: What the form can send

    var server: ConversationServerAddress? {
        try? ConversationServerAddress(address)
    }

    private var hasToken: Bool {
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Plain HTTP to the server with a token: the app refuses it with no agreement.
    /// For a refresh with no new token, the robot keeps the agreement it has.
    var asksAboutPlainHTTP: Bool {
        kind == .server && server?.isReadableOnNetwork == true && hasToken
    }

    /// Whether the call carries a secret over a link that anyone on the network can read.
    func asksAboutPlainLink(_ route: ConversationTokenRoute) -> Bool {
        guard kind == .server, hasToken || server?.hasQuery == true else { return false }
        return route == .plain || needsPlainLink
    }

    var request: ConversationToolSourceRequest? {
        switch kind {
        case .space:
            let name = space.trimmingCharacters(in: .whitespacesAndNewlines)
            return ConversationToolSourceRequest.isSpaceName(name) ? .space(name) : nil
        case .server:
            guard let server else { return nil }
            let secret = ConversationServerToken(token)
            guard secret != nil || !hasToken else { return nil }
            let name = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            guard name.isEmpty || ConversationServerAddress.alias(from: name) != nil else { return nil }
            return .server(
                server,
                alias: name.isEmpty ? nil : name,
                token: secret,
                allowsPlainHTTP: asksAboutPlainHTTP && agreesToPlainHTTP
            )
        }
    }

    func canAdd(over route: ConversationTokenRoute) -> Bool {
        guard !isAdding, request != nil else { return false }
        return (!asksAboutPlainHTTP || agreesToPlainHTTP) && (!asksAboutPlainLink(route) || agreesToPlainLink)
    }

    /// The first mistake in the form, once the reader left the field that has it.
    var mistake: String? {
        guard hasLeftField else { return nil }
        switch kind {
        case .space:
            guard !space.isEmpty, request == nil else { return nil }
            return String(localized: .reachy("Write a Space as owner/name."))
        case .server:
            return addressMistake ?? tokenMistake
        }
    }

    private var addressMistake: String? {
        guard !address.isEmpty else { return nil }
        let problem: ConversationServerAddress.Problem
        do throws(ConversationServerAddress.Problem) {
            _ = try ConversationServerAddress(address)
            return nil
        } catch {
            problem = error
        }
        return switch problem {
        case .notAnAddress:
            String(localized: .reachy("Write the whole address, with https:// at the start."))
        case .holdsCredentials:
            String(localized: .reachy("Take the user name and password out of the address. Use the token."))
        case .needsHTTPS:
            String(localized: .reachy(
                "Plain HTTP works only on your own network: a private IP address or a name that ends in .local."
            ))
        }
    }

    private var tokenMistake: String? {
        guard hasToken, ConversationServerToken(token) == nil else { return nil }
        return String(localized: .reachy("A token has no spaces or line breaks. Paste it without the word Bearer."))
    }

    // MARK: The call

    /// True when the source is on the robot.
    func add(to skills: TalkSkillsModel, app: RobotApp, session: RobotSession) async -> Bool {
        hasLeftField = true
        guard canAdd(over: session.conversationTokenRoute), let request else { return false }
        isAdding = true
        failure = nil
        defer { isAdding = false }
        let answer = await skills.add(
            request,
            allowsPlainLink: agreesToPlainLink && asksAboutPlainLink(session.conversationTokenRoute),
            app: app,
            session: session
        )
        switch answer {
        case .added:
            forget()
            return true
        case .needsPlainLink:
            // Nothing went out, so the token stays for the answer to the question.
            needsPlainLink = true
            return false
        case let .failed(message):
            failure = message
            forget()
            return false
        }
    }

    /// Drops the token, and what was agreed for it.
    func forget() {
        token = ""
        agreesToPlainLink = false
        needsPlainLink = false
    }
}

extension AddSkillModel: @MainActor CustomReflectable {
    var customMirror: Mirror {
        Mirror(self, children: ["kind": kind, "hasToken": hasToken])
    }
}

#if DEBUG
    extension AddSkillModel {
        static func preview(
            kind: Kind = .server,
            space: String = "",
            address: String = "",
            alias: String = "",
            refreshing: String? = nil,
            hasToken: Bool = false,
            hasLeftField: Bool = false,
            needsPlainLink: Bool = false,
            isAdding: Bool = false,
            failure: String? = nil
        ) -> AddSkillModel {
            let model = AddSkillModel(kind: kind, refreshing: refreshing)
            model.space = space
            model.address = address
            if refreshing == nil {
                model.alias = alias
            }
            // Dots on the screen, and not a token of anybody.
            model.token = hasToken ? "preview" : ""
            model.hasLeftField = hasLeftField
            model.needsPlainLink = needsPlainLink
            model.isAdding = isAdding
            model.failure = failure
            return model
        }
    }
#endif

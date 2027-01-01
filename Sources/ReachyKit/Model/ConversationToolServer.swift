import Foundation
import Network

/// The bearer token of somebody else's server, on its one way to the robot.
///
/// A type of its own so that nothing prints it by accident: a description, a debug
/// description and a mirror all give the same placeholder, and there is no `Codable`.
/// The robot keeps the token in the app's own `.env`; this device keeps it nowhere.
public struct ConversationServerToken: Hashable, Sendable {
    let value: String

    /// Nil for a token the app refuses: empty, or with a space, a line break or a
    /// character that does not print. The app writes it as one line of its `.env`.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isOneWord = trimmed.unicodeScalars.allSatisfy { scalar in
            !scalar.properties.isWhitespace && !CharacterSet.controlCharacters.contains(scalar)
        }
        guard !trimmed.isEmpty, isOneWord else { return nil }
        value = trimmed
    }
}

extension ConversationServerToken: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "<token>" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

/// The address of an MCP server, under the app's own rules (`validate_http_mcp_url`),
/// so that a wrong one is refused on this device and not sent.
public struct ConversationServerAddress: Hashable, Sendable {
    public enum Problem: Error, Hashable, Sendable {
        case notAnAddress
        /// `https://user:password@host`. The app refuses it, and the address is no place for a secret.
        case holdsCredentials
        /// Plain HTTP to a host that is not on the local network.
        case needsHTTPS
    }

    public let url: String
    /// Plain HTTP to another machine: anyone on that network can read what the robot sends.
    public let isReadableOnNetwork: Bool
    /// A query can hold a key, so an address with one is treated as a secret.
    public let hasQuery: Bool
    private let host: String

    public init(_ text: String) throws(Problem) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: trimmed),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme)
        else { throw .notAnAddress }
        guard parts.user == nil, parts.password == nil else { throw .holdsCredentials }
        guard let literal = parts.host, !literal.isEmpty else { throw .notAnAddress }
        let host = Self.unmapped(LocalHost.bare(literal).lowercased())
        let isLoopback = LocalHost.isLoopback(host)
        guard scheme == "https" || isLoopback || LocalHost.isOnLocalNetwork(host) else { throw .needsHTTPS }
        url = trimmed
        self.host = host
        isReadableOnNetwork = scheme == "http" && !isLoopback
        hasQuery = parts.percentEncodedQuery?.isEmpty == false
    }

    /// Whether `text` is meant as an address and not as a Space.
    public static func isAddress(_ text: String) -> Bool {
        text.contains("://")
    }

    /// The name the app gives the server when the owner gives none.
    public var defaultAlias: String {
        Self.alias(from: host) ?? "server"
    }

    /// The app's `normalize_space_alias`. Nil when nothing of `text` is left.
    public static func alias(from text: String) -> String? {
        let words = text.unicodeScalars.split { scalar in
            !(scalar.isASCII && CharacterSet.alphanumerics.contains(scalar))
        }
        guard let first = words.first?.first else { return nil }
        let name = words.map { String(String.UnicodeScalarView($0)) }.joined(separator: "_")
        return CharacterSet.decimalDigits.contains(first) ? "space_" + name : name
    }

    /// An IPv4 address inside an IPv6 one is judged as IPv4, as the app does.
    private static func unmapped(_ host: String) -> String {
        guard let address = IPv6Address(host), address.isIPv4Mapped else { return host }
        return address.rawValue.suffix(4).map(String.init).joined(separator: ".")
    }

    /// `text` with no user, query or fragment in any address it quotes, because each of
    /// them can hold a secret. The app quotes an address it refuses, query included.
    public static func redacting(_ text: String) -> String {
        text.replacing(/(?<scheme>[A-Za-z][A-Za-z0-9+.\-]*:\/\/)(?<rest>[^\s"'<>]+)/) { match in
            let rest = match.output.rest.prefix { $0 != "?" && $0 != "#" }
            let authorityEnd = rest.firstIndex(of: "/") ?? rest.endIndex
            let authority = rest[..<authorityEnd]
            let host = authority.lastIndex(of: "@").map { authority[authority.index(after: $0)...] } ?? authority
            return match.output.scheme + host + rest[authorityEnd...]
        }
    }
}

/// What `tool_spaces.add` installs, or reads again when the robot has it.
public enum ConversationToolSourceRequest: Hashable, Sendable {
    /// A Hugging Face Space, `owner/name`.
    case space(String)
    /// An MCP server (app 1.3.1). `alias` and `token` nil keep what the robot has.
    case server(
        ConversationServerAddress,
        alias: String?,
        token: ConversationServerToken?,
        allowsPlainHTTP: Bool
    )

    /// The app's `_SLUG_PATTERN`.
    public static func isSpaceName(_ text: String) -> Bool {
        text.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._\-]*\/[A-Za-z0-9][A-Za-z0-9._\-]*/) != nil
    }

    /// The name that the list shows when this is installed.
    public var name: String {
        switch self {
        case let .space(slug): slug
        case let .server(address, alias, _, _):
            alias.flatMap(ConversationServerAddress.alias) ?? address.defaultAlias
        }
    }

    var token: ConversationServerToken? {
        guard case let .server(_, _, token, _) = self else { return nil }
        return token
    }

    /// Whether the call itself must not be readable on the network.
    public var holdsSecret: Bool {
        guard case let .server(address, _, token, _) = self else { return false }
        return token != nil || address.hasQuery
    }

    var parameters: [String: RemoteValue] {
        switch self {
        case let .space(slug):
            return ["slug": .string(slug)]
        case let .server(address, alias, token, allowsPlainHTTP):
            var parameters: [String: RemoteValue] = [
                "slug": .string(address.url),
                "allow_insecure_http": .bool(allowsPlainHTTP),
            ]
            if let alias {
                parameters["alias"] = .string(alias)
            }
            if let token {
                parameters["token"] = .string(token.value)
            }
            return parameters
        }
    }
}

extension ConversationToolSourceRequest: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "add \(name)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

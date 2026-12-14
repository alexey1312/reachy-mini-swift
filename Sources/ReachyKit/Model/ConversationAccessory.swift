import Foundation

/// What is on the robot's NFC reader: a hat, a spare tag, or nothing (app 1.3.0).
///
/// The tag carries the personality, and the robot does the switch itself: a linked hat
/// changes Reachy's personality, and the app goes back to its default when the hat comes
/// off. So a client shows this and does not act on it. The change of personality arrives
/// apart, as ``ConversationEvent/personality(_:)``.
public enum ConversationAccessory: Sendable, Equatable {
    /// `unavailable`. Most robots have no reader, so this is the usual answer.
    case noReader
    /// `none`: the reader works and nothing is on it.
    case empty
    /// A tag with no content. The app starts a conversation that gives it a personality.
    case blank
    /// `known`: the tag names a personality that this robot has. The value is the
    /// identifier that ``ConversationPersonalities/current`` carries.
    case linked(String)
    /// `unknown`: the tag carries something this robot cannot use, such as a personality
    /// that was deleted.
    case unrecognized
    /// A state this build does not know, carried as itself (project rule 3).
    case unknown(String)

    init(state: String, personality: String?) {
        switch state {
        case "unavailable": self = .noReader
        case "none": self = .empty
        case "blank": self = .blank
        case "known":
            // A link that names nothing is a tag this client cannot use either.
            self = personality.map(Self.linked) ?? .unrecognized
        case "unknown": self = .unrecognized
        case let other: self = .unknown(other)
        }
    }

    /// Whether a tag is on the reader, as far as this build can tell.
    public var isOnReader: Bool {
        switch self {
        case .blank, .linked, .unrecognized: true
        case .noReader, .empty, .unknown: false
        }
    }
}

extension ConversationAccessory: Decodable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            state: container.decode(String.self, forKey: .state),
            personality: container.decodeIfPresent(String.self, forKey: .personality)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case state
        case personality
    }
}

/// The reply to `rfid.status`. The pushed `rfid.tag` carries the same object.
///
/// The object also describes the reader: its port, its driver and its error. Nothing here
/// reads them, because an `unavailable` state already says that there is nothing to show.
struct ConversationAccessoryReply: Decodable {
    let accessory: ConversationAccessory
}

extension ConversationAccessory {
    /// The app reads the tag (5 s at most) and then waits 12 s for the daemon to write it.
    static let linkTimeout: Duration = .seconds(20)
    /// The app waits 30 s for the daemon to erase the tag.
    static let eraseTimeout: Duration = .seconds(35)
}

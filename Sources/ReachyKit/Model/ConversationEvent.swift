import Foundation
import ReachyJSON

/// One thing the conversation app said, unasked.
///
/// **One stream of an enum rather than a stream per notification kind**, and the
/// reason is that the merge is unavoidable either way. Over the relay the daemon
/// fans each method out separately, so three subscriptions would have to be merged
/// in a task group before anything could read them; over the LAN socket they all
/// arrive on one connection, so three streams would mean a fan-out table. The merge
/// exists in both arms, so it belongs *below* this type, written once, rather than
/// above it in every consumer.
///
/// The other half of the argument is ordering. These are one conversation, and the
/// order between them carries meaning: "the assistant is speaking" and the line it
/// spoke must not be interleavable by the transport. Separate streams have no order
/// between them at all. A consumer wanting one kind filters, which costs nothing and
/// cannot fall out of step — ``RobotSession/conversationTurns(for:)`` is that filter.
public enum ConversationEvent: Sendable, Equatable {
    /// `conversation.turn` — the app's own mapped state, emitted only on change.
    case turn(ConversationTurn)
    /// `conversation.transcript` — what was actually said.
    case transcript(ConversationLine)
    /// `conversation.level` — the audio meter, about 15 frames a second.
    case level(ConversationLevel)
    /// `conversation.phase` with `phase: "ended"` — the app ended the conversation
    /// itself, and says so before it stops. `reason` is the app's own word; `sleep`
    /// is the one it sends, from its go-to-sleep tool (app 1.2.0).
    case ended(reason: String?)
    /// `conversation.personality` — the personality in use changed (app 1.3.0).
    ///
    /// The app pushes it for each change, whoever asked for it: a client, the app's own
    /// page, or an NFC hat on the robot's head. The value is the identifier that
    /// ``ConversationPersonalities/current`` carries.
    case personality(String)
    /// `rfid.tag` — a hat or a tag went on the robot's NFC reader or came off it (app 1.3.0).
    ///
    /// The app pushes it only on a change, so a client that has just arrived reads the
    /// present state with ``ConversationChannel/accessory()``.
    case accessory(ConversationAccessory)
    /// A transport seam, not a frame the app sent.
    ///
    /// Today's `turns()` reconnects silently, which is right for a caption — a
    /// caption that flickered on every blip would be worse than one that lags. It is
    /// wrong for a record: an app before 1.2.0 keeps no transcript, so anything said
    /// while the socket was down is gone, and a reader who is not told simply reads two
    /// unrelated utterances as consecutive. These are what let a transcript draw the
    /// gap, and what tell it when to ask a later app for the lines it missed
    /// (`conversation.history`).
    case opened
    case closed
}

/// Who is talking. Shared by the transcript and the meter, which name the same roles.
public enum ConversationRole: Sendable, Equatable, Decodable {
    case user
    case assistant
    /// A role this build has not heard of. Carried rather than dropped, the way
    /// ``ConversationTurn/unknown(_:)`` is — a future `tool` role should appear in a
    /// transcript as itself, not vanish out of the middle of a conversation.
    case unknown(String)

    public init(from decoder: any Decoder) throws {
        switch try decoder.singleValueContainer().decode(String.self) {
        case "user": self = .user
        case "assistant": self = .assistant
        case let other: self = .unknown(other)
        }
    }
}

/// One utterance, as the app reported it.
///
/// **`isFinal` is `false` for a line that is still being heard.** Up to app 1.1 both
/// emission sites passed `True`. App 1.2.0 also sends the user's words while they are
/// spoken, debounced, each frame carrying the whole line so far
/// (`_emit_debounced_partial`). So a caller replaces a trailing non-final line of the
/// same role, and appends everything else.
///
/// **`sequence` is the app's own number for a final line, from app 1.2.0.** The same
/// number is on the live frame and on that line in `conversation.history`, which is
/// what lets a reader join the two without a duplicate. One counter numbers every
/// recorded event of a run, so the numbers rise and are not consecutive. A line that
/// is not final has none, and neither has any line of an older app.
///
/// No identity beyond that. A screen that needs row identity wraps this and mints its
/// own, because a line with no `sequence` has nothing two decodes agree on.
public struct ConversationLine: Sendable, Equatable, Decodable {
    public let role: ConversationRole
    public let text: String
    public let isFinal: Bool
    public let sequence: Int?

    public init(role: ConversationRole, text: String, isFinal: Bool = true, sequence: Int? = nil) {
        self.role = role
        self.text = text
        self.isFinal = isFinal
        self.sequence = sequence
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        role = try container.decode(ConversationRole.self, forKey: .role)
        text = try container.decode(String.self, forKey: .text)
        // Absent means final: the app's own parameter defaults to `True`, so a frame
        // that omits it is a whole utterance rather than a fragment of one.
        isFinal = try container.decodeIfPresent(Bool.self, forKey: .isFinal) ?? true
        sequence = try container.decodeIfPresent(Int.self, forKey: .sequence)
    }

    private enum CodingKeys: String, CodingKey {
        case role
        case text
        case isFinal = "final"
        case sequence = "seq"
    }
}

/// One reading of the audio meter, per role.
///
/// The app scales RMS by six and clamps it to `0...1` before sending, so this is
/// already a drawable fraction rather than a physical measurement. It is clamped
/// again here, because a meter is a width and a value past one draws outside its
/// track.
///
/// **The non-finite case is handled in the initialiser and not in the decoder**, and
/// the difference is that only one of them can happen. `JSONCodec.daemon` leaves
/// Foundation's non-conforming float strategy at `.throw`, so `NaN` and `Infinity`
/// cannot cross the wire at all — a guard in `init(from:)` would be unreachable code
/// dressed as defence. What *is* reachable is this client constructing one: a
/// preview fixture, a test. `min`/`max` propagate `NaN` rather than clamping it, and
/// a `NaN` reaching a meter's `frame(width:)` is a layout crash, so it is pinned to
/// zero here. Only `NaN` — the infinities clamp correctly on their own, and an
/// infinite reading means "louder than the track", which is what the ceiling is for.
public struct ConversationLevel: Sendable, Equatable, Decodable {
    public let role: ConversationRole
    public let rms: Double

    public init(role: ConversationRole, rms: Double) {
        self.role = role
        self.rms = rms.isNaN ? 0 : min(max(rms, 0), 1)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            role: container.decode(ConversationRole.self, forKey: .role),
            rms: container.decode(Double.self, forKey: .rms)
        )
    }

    private enum CodingKeys: String, CodingKey {
        case role
        case rms
    }
}

public extension ConversationEvent {
    /// The one reader both transports call, so the two arms cannot drift apart on
    /// what a frame means.
    ///
    /// Returns nil for anything this client does not consume, and each of those is a
    /// decision rather than an omission:
    ///
    /// - `conversation.activity` is the *raw* backend reason. The app's own web UI
    ///   subscribes to it and maps it to an orb state itself; `conversation.turn` is
    ///   that mapping done server-side, and the comment beside it in `console.py`
    ///   says it exists "for clients without that mapping (mobile)" — which is this
    ///   one. Consuming both would be reading the same fact twice, out of step.
    /// - `conversation.latency` and `conversation.vad` (app 1.2.0) are measurements for
    ///   the app's own page. No screen here draws them.
    /// - A `conversation.phase` other than `ended`. The app sends no other today, and
    ///   an unknown phase must not read as an ending.
    /// - A reply carries an `id` and belongs to a caller, not to this stream.
    static func decoded(from data: Data) -> ConversationEvent? {
        guard let frame = try? JSONCodec.daemon.decode(Frame.self, from: data) else { return nil }
        return frame.event
    }

    /// Just enough of a notification to route it. `params` is decoded six ways
    /// because one `method` chooses which of them is meaningful, and a shape that
    /// does not fit decodes to nil rather than throwing the whole frame away.
    ///
    /// `conversation.history` answers a list of these same frames, so its reply
    /// decodes through this type too (`ConversationHistoryReply`).
    internal struct Frame: Decodable {
        struct Parameters: Decodable {
            let state: ConversationTurn?
            let line: ConversationLine?
            let level: ConversationLevel?
            let phase: String?
            let reason: String?
            let profile: String?
            let accessory: ConversationAccessory?

            init(from decoder: any Decoder) throws {
                let keyed = try? decoder.container(keyedBy: CodingKeys.self)
                state = try? keyed?.decodeIfPresent(ConversationTurn.self, forKey: .state)
                phase = try? keyed?.decodeIfPresent(String.self, forKey: .phase)
                reason = try? keyed?.decodeIfPresent(String.self, forKey: .reason)
                profile = try? keyed?.decodeIfPresent(String.self, forKey: .profile)
                accessory = try? keyed?.decodeIfPresent(ConversationAccessory.self, forKey: .accessory)
                line = try? ConversationLine(from: decoder)
                level = try? ConversationLevel(from: decoder)
            }

            private enum CodingKeys: String, CodingKey {
                case state
                case phase
                case reason
                case profile
                case accessory
            }
        }

        let method: String?
        let params: Parameters?
    }
}

extension ConversationEvent.Frame {
    var event: ConversationEvent? {
        switch method {
        case "conversation.turn":
            params?.state.map(ConversationEvent.turn)
        case "conversation.transcript":
            params?.line.map(ConversationEvent.transcript)
        case "conversation.level":
            params?.level.map(ConversationEvent.level)
        case "conversation.phase":
            params?.phase == "ended" ? .ended(reason: params?.reason) : nil
        case "conversation.personality":
            params?.profile.map(ConversationEvent.personality)
        case "rfid.tag":
            params?.accessory.map(ConversationEvent.accessory)
        default:
            nil
        }
    }
}

/// The reply to `conversation.history` (app 1.2.0): the final lines of this run of the
/// app, oldest first.
///
/// The app keeps the last 200 recorded events in memory and loses them when it stops.
/// It records final transcript lines and latency readings, and this keeps the lines.
struct ConversationHistoryReply: Decodable {
    let lines: [ConversationLine]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let frames = try container.decodeIfPresent([ConversationEvent.Frame].self, forKey: .events) ?? []
        lines = frames.compactMap { frame in
            guard case let .transcript(line) = frame.event else { return nil }
            return line
        }
    }

    private enum CodingKeys: String, CodingKey {
        case events
    }
}

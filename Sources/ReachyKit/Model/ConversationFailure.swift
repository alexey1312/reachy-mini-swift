import Foundation

/// Why a call to the conversation app did not do what was asked.
///
/// One vocabulary for both transports. The LAN arm reads it off the frame's `error`
/// object; the relay arm converts ``RemoteControlChannel/Failure`` into it. Both go
/// through ``init(code:message:reason:)``, so the mapping that matters most —
/// `-32601` means this build of the app has no such method — exists in exactly one
/// place and the two paths cannot drift.
public enum ConversationFailure: Error, Equatable, Sendable {
    /// The app answered `-32601`. A build without this method, which the caller
    /// hides the control for rather than reports: an app cannot grow a method
    /// mid-session, so there is nothing a reader could act on.
    case methodNotFound
    /// The app answered, and said no.
    ///
    /// `code` is optional because one path genuinely has none:
    /// ``RemoteControlChannel/Failure/robot(_:)`` carries a message and nothing else,
    /// and inventing a zero there would hand callers a number to branch on that no
    /// robot ever sent.
    case rejected(code: Int?, reason: ConversationReason?, message: String)
    case timedOut
    /// The socket failed, or the answer was not JSON-RPC.
    case unreachable
}

/// The app's and the daemon's own stable failure codes.
///
/// Both sides treat these as a contract — the app's web client calls it "the stable
/// reason" and maps about twenty of them to copy — so they are matched here rather
/// than reinvented. Open, because the set grows: an unrecognised one is carried as
/// itself so a screen can still show the robot's own word.
public enum ConversationReason: Equatable, Sendable {
    /// No app is running at all: the daemon's relay says so (`-32000`, "no app is
    /// running") when it has no app to relay to.
    case notRunning
    /// The app is running and its voice backend is not connected — at startup, and
    /// again through the reconnect a personality or backend change starts. The app
    /// sends this as `not_running` too, from `conversation.say` and
    /// `conversation.interrupt`; ``ConversationFailure/init(code:message:reason:relayed:)``
    /// tells the two apart. Not a verdict: the backend comes back on its own.
    case backendNotConnected
    /// The relay reached for the app's `/rpc` and could not get there, or the
    /// connection dropped with the call in flight. The app is there; it is not
    /// answering.
    case appUnavailable
    /// The app's event loop is not up yet. Only the personality and voice operations
    /// raise it — `conversation.status` never does — and the app's own web client
    /// retries any failure every two seconds against a ninety-second deadline
    /// (`untilReady`), so a first failure carrying this is not a failure yet.
    case loopUnavailable
    case invalidParameters
    case profileLocked
    case unknownProfile
    case missingVoice
    case voiceApplyFailed
    /// `language.set` with a value that is neither `auto` nor a two-letter code.
    case invalidLanguage
    /// The app could not read or write its memory file.
    case memoryUnavailable
    /// The app was started with `--no-camera`, and `vision.set` refuses to switch it on.
    case cameraForcedOff
    /// `personalities.save` without `overwrite`, for a name the app has.
    case profileExists
    /// A personality name outside letters, digits, `-` and `_`.
    case invalidName
    /// Instructions that are empty or only white space.
    case invalidInstructions
    /// `personalities.delete` of the personality in use or the one the app starts with.
    case profileInUse
    /// `personalities.delete` of a personality that ships with the app.
    case notDeletable
    /// The app could not write or delete the profile on the robot's disk.
    case profileSaveFailed
    case profileDeleteFailed
    /// `tool_spaces.add` of something that is neither a Space nor an address, and from
    /// app 1.3.1 also an address or a token the app refuses.
    case invalidToolSource
    /// Two sources would give their tools the same prefix.
    case toolSourceNameTaken
    /// The source did not answer with its tools, or refused the token.
    case toolSourceInstallFailed
    case toolSourceNotInstalled
    case toolSourceRemoveFailed
    /// `profile_tools.save` with a tool that nothing offers now.
    case invalidToolSelection
    case unknown(String)

    init(_ wire: String) {
        self = Self.known[wire] ?? .unknown(wire)
    }

    /// A table rather than a `switch`: one arm per reason put the initialiser past
    /// SwiftLint's cyclomatic limit.
    private static let known: [String: ConversationReason] = [
        "not_running": .notRunning,
        "app_unavailable": .appUnavailable,
        "loop_unavailable": .loopUnavailable,
        "invalid_params": .invalidParameters,
        "profile_locked": .profileLocked,
        "unknown_profile": .unknownProfile,
        "missing_voice": .missingVoice,
        "voice_apply_failed": .voiceApplyFailed,
        "invalid_language": .invalidLanguage,
        "memory_unavailable": .memoryUnavailable,
        "camera_forced_off": .cameraForcedOff,
        "profile_exists": .profileExists,
        "invalid_name": .invalidName,
        "invalid_instructions": .invalidInstructions,
        "profile_in_use": .profileInUse,
        "not_deletable": .notDeletable,
        "profile_save_failed": .profileSaveFailed,
        "profile_delete_failed": .profileDeleteFailed,
        "invalid_tool_space_slug": .invalidToolSource,
        "tool_space_alias_conflict": .toolSourceNameTaken,
        "tool_space_install_failed": .toolSourceInstallFailed,
        "tool_space_not_installed": .toolSourceNotInstalled,
        "tool_space_remove_failed": .toolSourceRemoveFailed,
        "profile_disable_failed": .toolSourceRemoveFailed,
        "invalid_tool_selection": .invalidToolSelection,
    ]
}

public extension ConversationFailure {
    /// The one place `-32601` becomes ``methodNotFound``, and the one place the two
    /// meanings of `not_running` are told apart.
    ///
    /// `relayed` says whether the daemon's relay stood between this client and the
    /// app. The daemon raises `not_running` when no app is running; the app raises
    /// the same reason, with the same `-32000`, whenever its voice backend is not
    /// connected. On the LAN this client talks to the app alone, so it is always the
    /// app's. Over the relay the daemon's own sentence is the only thing that
    /// differs (`jsonrpc_relay.py`, `_ensure_app_ws`).
    init(code: Int?, message: String, reason: String?, relayed: Bool = false) {
        guard code != -32601 else {
            self = .methodNotFound
            return
        }
        var mapped = reason.map(ConversationReason.init)
        if mapped == .notRunning, !(relayed && message == Self.relayHasNoApp) {
            mapped = .backendNotConnected
        }
        self = .rejected(code: code, reason: mapped, message: message)
    }

    /// What the daemon's relay says when it has no running app to relay to.
    private static let relayHasNoApp = "no app is running"

    /// The relay's failures in the same words as the app's own.
    ///
    /// `.closed` becomes ``unreachable`` rather than a case of its own: to a caller
    /// they are the same fact — the app cannot be reached — and the data channel
    /// closing is the relay's version of the LAN socket failing.
    init(relay failure: RemoteControlChannel.Failure) {
        switch failure {
        case let .rpc(code, message, reason):
            self.init(code: code, message: message, reason: reason, relayed: true)
        case .timedOut:
            self = .timedOut
        case .closed:
            self = .unreachable
        case let .robot(message):
            self = .rejected(code: nil, reason: nil, message: message)
        // Carried as the relay's own sentence: `unreachable` would say the app is
        // gone, when it is the daemon's relay in front of it that went quiet.
        case .relaySilent:
            self = .rejected(code: nil, reason: nil, message: failure.localizedDescription)
        }
    }

    /// The reason, where there is one. Nil for the three cases that are about the
    /// transport rather than about what the app said.
    var reason: ConversationReason? {
        guard case let .rejected(_, reason, _) = self else { return nil }
        return reason
    }
}

extension ConversationFailure: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .methodNotFound:
            "This build of the app does not have that control"
        case let .rejected(_, _, message):
            message
        case .timedOut:
            "The app did not answer in time"
        case .unreachable:
            "The conversation app could not be reached"
        }
    }
}

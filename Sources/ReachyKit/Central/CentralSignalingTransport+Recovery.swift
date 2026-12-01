import Foundation

/// How the transport keeps a live session through a drop of central (#237).
///
/// Central only introduces the two peers. Once the robot has offered, video, audio and
/// the data channel go between the phone and the robot, and a drop of this phone's
/// stream from central does not touch them. Daemon 1.13.0 keeps such a session on its
/// side too (pollen-robotics/reachy_mini#1480): it judges a session on its peer link,
/// and it keeps the local WebRTC connection when its own central leg comes back.
///
/// So while the transport holds a session that the robot offered for, the end of the
/// stream is not the end of the session. The transport keeps the session, waits, and
/// opens the stream again, for as long as its consumer listens. The producer list on
/// the new stream starts no second negotiation, because `negotiate` asks only while no
/// session is held.
///
/// The peer connection stays the judge of the session. A peer that really dies still
/// says so: `CameraSession` reads its `failed` as a stall and dials again, and that
/// cancels the stream and this wait with it. Before the offer there is nothing to keep:
/// the offer goes to the stream that dropped, so the drop ends the attempt as before.
///
/// A file of its own because the actor's file is near SwiftLint's length limit.
extension CentralSignalingTransport {
    /// How one pass over the stream ended, when it ended with a word.
    enum StreamEnd: Equatable, Sendable {
        case disconnected
        case failed(CentralRelayClient.Failure)
    }

    /// Short, because a phone that changes networks has central back in a moment.
    static let defaultReconnectDelay: Duration = .seconds(1)
    /// How often the wait doubles: 1, 2, 4 s, and then 8 s for as long as central stays
    /// away. The robot's own cap is 10 s while it keeps a session
    /// (`KEPT_SESSIONS_MAX_RECONNECT_INTERVAL`).
    static let reconnectDoublings = 3

    /// The wait before the stream is opened again, after this many attempts that did
    /// not connect.
    static func reconnectWait(first: Duration, attempts: Int) -> Duration {
        first * (1 << min(max(attempts, 0), reconnectDoublings))
    }

    /// Whether the transport holds a session that the robot has offered for.
    var holdsOfferedSession: Bool {
        sessionID != nil && offeredSessionID == sessionID
    }

    /// Whether an end of the stream can leave a held session alone. Central that is
    /// away or busy can: a 5xx or a 429. Central that refuses this account cannot: the
    /// person has to sign in again, and the screen has to say so. Any other 4xx is a
    /// refusal too, and opening the same stream again gets the same answer.
    static func isTransient(_ end: StreamEnd) -> Bool {
        switch end {
        case .disconnected, .failed(.rateLimited): true
        case let .failed(.http(code)): code >= 500
        case .failed(.noToken), .failed(.unauthorized): false
        }
    }

    /// Whether an `endSession` for the held session is central's bookkeeping. Daemon
    /// 1.13.0 keeps a session whose peer link is live when central ends it with no
    /// reason, so this end of it stays too. An older robot ends the session, and so
    /// does this transport.
    func isAdvisory(_ reason: String?) -> Bool {
        reason == nil && robotKeepsLiveSessions && holdsOfferedSession
    }

    /// Notes the first drop, waits, and says whether to open the stream again. False
    /// when the wait was cancelled: the consumer went away.
    ///
    /// `attempts` counts the streams opened again since the last one that connected.
    func waitToReconnect(after end: StreamEnd, attempts: Int) async -> Bool {
        if attempts == 0 {
            await note(Self.dropNote(end))
        }
        // A limit counts every request against the token, so that wait starts at its longest.
        let doublings = end == .failed(.rateLimited) ? Self.reconnectDoublings : attempts
        let wait = Self.reconnectWait(first: reconnectDelay, attempts: doublings)
        isWaitingToReconnect = true
        defer { isWaitingToReconnect = false }
        return await (try? Task.sleep(for: wait)) != nil
    }

    /// The stream is up. Only a stream opened again after a drop writes a note.
    func streamConnected(after attempts: Int) async {
        guard attempts > 0 else { return }
        await note("The relay event stream is back, after \(attempts) attempt(s). The session continues.")
    }

    // MARK: - Words for the journal

    /// English with no address in it, like every other detail; the journal scrubs it
    /// all the same.
    static func dropNote(_ end: StreamEnd) -> String {
        let cause = switch end {
        case .disconnected: "The relay event stream dropped."
        case let .failed(failure): "The relay event stream failed: \(describe(failure))"
        }
        return cause + " The live session stays, and the stream reconnects."
    }

    static let advisoryEndNote = "The relay ended the session with no reason. "
        + "The robot keeps a session while its peer link is live, so this one stays."
}

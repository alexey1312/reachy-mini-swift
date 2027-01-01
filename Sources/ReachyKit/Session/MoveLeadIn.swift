import Foundation

/// The walk to a move's first frame, before the move.
///
/// Two transports, two ways. The relay's `play_recorded_move` carries
/// `initial_goto_duration` (every daemon we accept has it, 1.9.0 included), so the
/// robot does the walk inside the move. The HTTP play route has no such field, so
/// there the walk is a `goto` of its own and the play follows it.
///
/// `/ws/sdk` also takes the relay's command on the LAN, and is not used: a move
/// started there is not on `/api/move/running`, so the widget, a second device and
/// this app's own Stop could neither see it nor end it.
public enum MoveLeadIn {
    /// Upstream's own value for a recorded move (`examples/recorded_moves.py`).
    public static let duration: TimeInterval = 1.0

    /// How long past its duration a walk may stay on the list before it is ended.
    static let grace: TimeInterval = 2.0
}

public extension MovePlaybackClient {
    /// Nothing to walk: the transport does it inside `playMove`, or cannot move.
    func gotoStart(dataset _: String, move _: String, duration _: TimeInterval) async throws -> String? {
        nil
    }

    /// Returns when the walk has ended, so the play does not run beside it.
    ///
    /// Before 1.14.0 the daemon would run both, and from 1.14.0 it would refuse the
    /// play. A walk is a fixed length, so one that is gone sooner did not finish:
    /// - seen on the list and gone early, somebody stopped it, and the play they
    ///   stopped must not follow. That is a `CancellationError`, which no screen reports.
    /// - never on the list, the robot refused it for a move it holds: `moveBusy`.
    ///
    /// - Parameter start: read before the `goto` was sent, so the walk cannot be
    ///   older than this says.
    func waitForLeadIn(
        _ uuid: String,
        since start: ContinuousClock.Instant,
        duration: TimeInterval,
        pollInterval: Duration = .milliseconds(100)
    ) async throws {
        let deadline = start + .seconds(duration + MoveLeadIn.grace)
        var seen = false
        while true {
            try Task.checkCancellation()
            // A failed read says nothing about the walk; the deadline still ends the wait.
            if let running = try? await runningMoveUUIDs() {
                if running.contains(uuid) {
                    seen = true
                } else if ContinuousClock.now - start >= .seconds(duration) {
                    return
                } else if seen {
                    throw CancellationError()
                } else {
                    throw ReachyKitError.moveBusy
                }
            }
            if ContinuousClock.now >= deadline {
                try await stopMove(uuid: uuid)
                return
            }
            try await Task.sleep(for: pollInterval)
        }
    }
}

extension RobotSession {
    /// Walks the robot to the first frame of `identity`, and answers with the walk's
    /// uuid once it is over, or `nil` where the transport needs no walk of its own.
    ///
    /// The walk is on screen as the move it leads into, so Stop works from here on.
    /// Throws a `CancellationError` when somebody did stop it.
    func leadIn(
        to identity: MovePlayback.Identity,
        client: any MovePlaybackClient
    ) async throws -> String? {
        let start = ContinuousClock.now
        let attemptID = connectionAttemptID
        let duration = configuration.leadInDuration
        guard let uuid = try await client.gotoStart(
            dataset: identity.dataset, move: identity.move, duration: duration
        ) else { return nil }
        // The connection may have ended while the reply was on its way.
        // Compared by attempt: a new connection has a client too, for another robot.
        guard connectionAttemptID == attemptID else { throw CancellationError() }
        leadInUUID = uuid
        moveActivity = .playing(MovePlayback(uuid: uuid, identity: identity))
        try await client.waitForLeadIn(uuid, since: start, duration: duration)
        guard isLeadingIn(uuid) else { throw CancellationError() }
        return uuid
    }

    /// Whether the walk still owns the screen: not stopped, and not disconnected.
    func isLeadingIn(_ uuid: String) -> Bool {
        if case let .playing(playback) = moveActivity {
            playback.uuid == uuid
        } else {
            false
        }
    }

    /// Whether the walk to a first frame is on screen, so that a Stop can end the start.
    var isLeadingIn: Bool {
        leadInUUID.map(isLeadingIn) ?? false
    }

    /// Ends a start whose robot changed, or whose robot a power change took meanwhile.
    func checkStart(_ attemptID: UUID) throws {
        guard connectionAttemptID == attemptID, powerTransition == nil else { throw CancellationError() }
    }

    /// The end of `playMove`, however it ended, and of the connection under it.
    func settleStart() {
        // A play that failed leaves the walk's phase behind; a play that worked has
        // replaced it, and a Stop owns its own.
        if let leadInUUID, isLeadingIn(leadInUUID) {
            moveActivity = nil
        }
        leadInUUID = nil
        isStartingMove = false
        moveStart = nil
        resumeMoveWaiters()
    }

    /// Lets `releaseMove` look again after a start or a Stop ended.
    func resumeMoveWaiters() {
        let waiters = moveWaiters
        moveWaiters = []
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Ends a start that Stop met before the move had an uuid of its own.
    ///
    /// The play may be on its way already, and a move that starts after its Stop has
    /// nobody left to end it, also when the person has left this robot by then.
    /// So the walk is stopped, `playMove` is let run out, and
    /// whatever the robot then holds is stopped too. Answers with what refused, and does
    /// nothing for a playback that is a move already.
    func endStart(of playback: MovePlayback, client: any MovePlaybackClient) async -> [String] {
        guard playback.uuid == leadInUUID else { return [] }
        let start = moveStart
        let attemptID = connectionAttemptID
        let robot = connectedIdentity
        try? await client.stopMove(uuid: playback.uuid)
        await start?.waitForEnd()
        guard connectionAttemptID == attemptID else {
            await endAbandoned(start, on: robot, client: client)
            return []
        }
        do {
            _ = try await client.stopRunningMoves()
            return []
        } catch {
            return Self.message(for: error).map { ["Move: \($0)"] } ?? []
        }
    }

    /// The rest of a Stop whose person left the robot meanwhile.
    ///
    /// It ends the move of its own start and no other. The person can be back on this
    /// robot with a sleep or a new dance, and another phone can have one there too.
    private func endAbandoned(_ start: MoveStart?, on robot: RobotIdentity?, client: any MovePlaybackClient) async {
        if let uuid = start?.uuid {
            let hasStopped = await (try? client.stopMove(uuid: uuid)) != nil
            // The daemon answers 500 for a move that is over, and a reply can get lost.
            // The robot has one player, so the sound of another move has to stay.
            let running = try? await client.runningMoveUUIDs()
            let isAlone = running.map { $0.subtracting([uuid]).isEmpty } ?? hasStopped
            if isAlone, !hasNewMove(on: robot) {
                try? await client.stopSound()
            }
        } else if start?.isUnknown == true {
            // The robot starts this move all the same, and nobody knows its uuid.
            // The robot is asked once: a longer search would meet the moves of another phone.
            guard let running = try? await client.runningMoveUUIDs(), !running.isEmpty else { return }
            // The question comes after the list: what the list names is older than a
            // command from a connection that begins later.
            while phase == .connecting(.handshaking), !Task.isCancelled {
                try? await Task.sleep(for: configuration.movePollInterval)
            }
            guard !canBeBack(on: robot) else { return }
            for uuid in running {
                try? await client.stopMove(uuid: uuid)
            }
            if !hasNewMove(on: robot) {
                try? await client.stopSound()
            }
        }
    }

    /// Whether the music on `robot` can be that of a move which came after the Stop.
    private func hasNewMove(on robot: RobotIdentity?) -> Bool {
        canBeBack(on: robot) && (isStartingMove || moveActivity != nil)
    }

    /// Whether the session can be on `robot` again. Only two different hardware ids say no:
    /// a robot can answer without its id, and a handshake has no identity yet.
    private func canBeBack(on robot: RobotIdentity?) -> Bool {
        switch phase {
        case .idle, .connecting(.failed): return false
        case .connecting(.handshaking): return true
        case let .connected(identity), let .unreachable(identity), let .lent(identity),
             let .connecting(.checkingBackend(identity)),
             let .connecting(.needsDaemonUpdate(identity, _)), let .connecting(.backendUnavailable(identity, _)):
            guard let new = identity.hardwareID, let old = robot?.hardwareID else { return true }
            return new == old
        }
    }
}

/// One call of `playMove`, for a Stop that must see it out.
///
/// It belongs to the call and not to the connection. A disconnect frees the controls at
/// once, but the robot still answers the play later, and starts the dance then.
@MainActor
final class MoveStart {
    /// The move, once the robot has answered the play.
    private(set) var uuid: String?
    /// The answer did not arrive, and the move can start all the same.
    private(set) var isUnknown = false
    private var isOver = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// Keeps what became of the play, for a Stop that has no other way to know.
    func record(_ play: () async throws -> String) async throws -> String {
        do {
            let answer = try await play()
            uuid = answer
            return answer
        } catch {
            // Not each lost link: a robot that nobody reached did not get the play.
            let isCut = (RobotSession.rootCause(of: error) as? URLError)?.code == .networkConnectionLost
            isUnknown = isCut || RobotSession.isTimeout(error) || RobotSession.isCancellation(error)
            throw error
        }
    }

    func waitForEnd() async {
        guard !isOver else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func end() {
        isOver = true
        let waiting = waiters
        waiters = []
        for waiter in waiting {
            waiter.resume()
        }
    }
}

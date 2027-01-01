import Foundation

/// Recorded moves, over the relay.
///
/// **The handles here are this app's, not the daemon's.** `play_recorded_move`
/// is fire-and-forget: the ack means "dispatched", and nothing comes back to
/// name the run. `stop_move` needs no name either — it interrupts whatever is
/// playing, whoever started it. So a handle is minted here to answer the one
/// question the session asks with it, "is the thing I started still going", and
/// it is never sent anywhere. `is_move_running` is what answers it, and it says
/// *whether*, never *which*.
///
/// A file of its own because `RemoteRobotConnection.swift` reached SwiftLint's
/// length limit; `playbackHandle` stays there, as an extension cannot store it.
public extension RemoteRobotConnection {
    /// No index route on this channel: the library comes off what this app kept
    /// from the robot's own network. See ``MovePlaybackClient/offersMoveIndex``.
    nonisolated var offersMoveIndex: Bool {
        false
    }

    /// The one place this transport is *ahead* of the HTTP one: a play there
    /// blocks until the dataset is on the robot, while `play_recorded_move` is
    /// fire-and-forget and would simply take a long time to start moving. Warming
    /// first turns that into a wait the user does not sit through.
    func preload(dataset: String) async throws {
        try await control.perform("preload_dataset", payload: ["dataset_name": .string(dataset)])
    }

    func playMove(dataset: String, move: String) async throws -> String {
        let handle = UUID().uuidString
        do {
            try await performMotion("play_recorded_move", payload: [
                "move_name": .string(move),
                "dataset_name": .string(dataset),
                // The robot walks to the first frame inside the move, so one
                // `stop_move` ends the walk and the move together.
                "initial_goto_duration": .number(MoveLeadIn.duration),
            ])
        } catch RemoteControlChannel.Failure.timedOut {
            // The ack comes only once the robot has loaded the dataset, and a cold
            // download outlasts the reply budget. The move may still start, so the
            // handle stays for `runningMoveUUIDs` to confirm or clear — which is
            // how `RobotSession.playMove` finds it.
            playbackHandle = handle
            throw RemoteControlChannel.Failure.timedOut
        }
        playbackHandle = handle
        return handle
    }

    /// The handle this connection dispatched, while the robot reports a move
    /// running. Empty otherwise — including for a handle from a previous launch,
    /// which nothing here can recognise.
    func runningMoveUUIDs() async throws -> Set<String> {
        guard let handle = playbackHandle else { return [] }
        let running = try await isMoveRunning()
        // The `await` above is a suspension point, and this is an actor: `stopMove`
        // and `playMove` both run inside it. Answering for a handle that has since
        // been replaced would clear the new dance's handle and let its monitor
        // count two misses while the robot is still moving.
        guard playbackHandle == handle else { return [] }
        // `nil` is a daemon that cannot say, which is not "not running": treating
        // the two alike ends playback the instant it starts.
        guard let running else { return [handle] }
        if !running {
            playbackHandle = nil
        }
        return running ? [handle] : []
    }

    /// Stops whatever is playing. The handle is not sent — there is nowhere to send
    /// it — so this stops a move somebody else started too, which is what the
    /// command does and what the session wants of it.
    ///
    /// Awaited by its echoed command, not by its `stopped` key. The ack is
    /// `{"status": "ok", "command": "stop_move", "stopped": …}`, and the channel
    /// routes a frame by `command` before it looks at any other key — so a wait on
    /// `stopped` never matched and sat out the whole reply budget.
    func stopMove(uuid _: String) async throws {
        try await control.perform("stop_move")
        playbackHandle = nil
    }

    /// Asks whether the robot runs any move, and stops it when it does.
    ///
    /// The default lists handles, and this transport holds only the one it
    /// minted, so a move from the widget, another device or an earlier launch
    /// would pass unseen. `is_move_running` sees every move task, and `stop_move`
    /// stops every one of them. `nil` is a daemon that cannot say, and the stop is
    /// sent then too: the daemon acks it as a no-op when nothing runs.
    ///
    /// The ack does not wait for the move to end. The move's loop reads the stop
    /// flag every 10 ms, which is well inside the round trip before the next play
    /// arrives.
    func stopRunningMoves() async throws -> Bool {
        guard try await isMoveRunning() != false else { return false }
        try await stopMove(uuid: "")
        return true
    }

    /// Walks the head, body and antennas back to the pose `gotoNeutral` sends over
    /// HTTP — the same numbers, since the neutral is the robot's, not the route's.
    func gotoNeutral(duration: TimeInterval) async throws -> String {
        try await gotoPose(.zeroPose, duration: duration)
    }

    /// One `goto_target`. The answer comes when the robot has arrived.
    ///
    /// **`head` is a flat 4×4 matrix, and six numbers are not a shorter spelling of it.**
    /// The daemon runs `np.array(cmd.head).reshape(4, 4)` before it starts the move
    /// (`daemon/commands.py`, 1.16.0). Six numbers raise there, and no answer comes back.
    /// `gotoNeutral` sent six zeros until this was read, so a relayed robot did not park.
    func gotoPose(_ target: TeleopTarget, duration: TimeInterval) async throws -> String {
        var payload = RemoteTeleopChannel.payload(for: target)
        payload["duration"] = .number(duration)
        try await performMotion("goto_target", payload: payload)
        let handle = UUID().uuidString
        playbackHandle = handle
        return handle
    }

    /// A command that takes the daemon's move slot.
    ///
    /// From 1.14.0 the slot refuses a second holder out loud
    /// (pollen-robotics/reachy_mini#1513), and every motion command answers with the
    /// same words. Those words are the robot's English, so they become the one case a
    /// caller can branch on. `MOVE_BUSY_ERROR` in `io/protocol.py`.
    func performMotion(_ command: String, payload: [String: RemoteValue] = [:]) async throws {
        do {
            try await control.perform(command, payload: payload)
        } catch let RemoteControlChannel.Failure.robot(message) where message == Self.moveBusyMessage {
            throw ReachyKitError.moveBusy
        }
    }

    private static let moveBusyMessage = "a move is already running"

    /// Nothing to send: `stop_move` silences the move's own sound as it interrupts
    /// it, so by the time this is reached the player is already quiet.
    func stopSound() async throws {}

    /// `get_state`'s `is_move_running`: any move task at all, with no way to ask
    /// which one.
    private func isMoveRunning() async throws -> Bool? {
        try await control.perform(
            "get_state",
            correlation: .replyKey("state"),
            expecting: StateReply.self
        ).state.isMoveRunning
    }
}

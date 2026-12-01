import Foundation
import ReachyJSON

/// The robot's software update over the relay, as its `update_progress` frames tell it.
///
/// From daemon 1.8.2 the data channel takes `start_update {pre_release}` and acks it with
/// `{"status": "ok", "command": "start_update"}`, or refuses it with
/// `{"error": "…", "command": "start_update"}` (`_spawn_webrtc_update`, `daemon/daemon.py`).
/// The job then reports `{"type": "update_progress", "status", "line"?, "error"?}` to
/// every client: one frame per log line with `status: "in_progress"`, and `failed` with an
/// `error` when the install raises. Four facts decide this design:
///
/// - **The frames carry no job id.** The daemon runs one update at a time (`busy_lock`),
///   so the ledger keeps one job, and the id is this device's own.
/// - **Nothing orders the frames against the ack.** The job starts on a thread of its own
///   before the ack goes out, so the ledger listens before `start_update` is sent.
/// - **A successful update sends no `done`.** It ends with `systemctl restart`, which takes
///   the daemon and the data channel down first. So the channel's end is the restart.
/// - **Before 1.13.0 the robot says nothing as it stops.** The peer connection fails, and the
///   camera replaces the peer, which leaves the channel open but empty for a while. So a
///   lost peer is the restart too: `channelLost()`, from the watch that `begin` starts.
///
/// After a lost peer, a frame of the same job proves that the daemon did not restart, and
/// `job(_:)` reads the job as still running. The relay has no other way to ask.
actor RelayUpdateLedger {
    static let type = "update_progress"

    private struct Record {
        /// Nil between the subscription and the ack: frames that arrive then are kept.
        var jobID: String?
        var lines: [String] = []
        var end: DaemonJob.Status?
        /// The channel ended or lost its peer after the job began.
        var lostChannel = false
        /// A frame of this job arrived after the loss, so the daemon did not restart.
        var heardSinceLoss = false

        /// Accepted, not ended, and not lost to a restart.
        var isRunning: Bool {
            jobID != nil && end == nil && (!lostChannel || heardSinceLoss)
        }
    }

    private var record: Record?
    private var followers: [UUID: AsyncStream<JobLogEvent>.Continuation] = [:]
    private var listening: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private let note: @Sendable (String) async -> Void

    init(note: @escaping @Sendable (String) async -> Void) {
        self.note = note
    }

    /// Subscribes before `start_update` is sent, and starts a new record. Every frame
    /// after this returns is buffered for the ledger, so none is lost to the race above.
    ///
    /// A job that still runs keeps its record. The robot runs one update at a time, so a
    /// second start is refused ("Update already in progress"), and the first job's log
    /// must still hear its frames and its end.
    func listen(to control: RemoteControlChannel) async {
        if record?.isRunning != true {
            record = Record()
        }
        guard listening == nil else { return }
        let frames = await control.broadcasts(ofType: Self.type, buffering: .unbounded)
        listening = Task { [weak self] in
            for await frame in frames {
                await self?.receive(frame)
            }
            await self?.channelEnded()
        }
    }

    /// The robot refused the update: there is no job to keep. A job that the robot
    /// accepted earlier stays.
    func discard() {
        guard record?.jobID == nil else { return }
        record = nil
    }

    /// The robot accepted the update. `isOpen` is asked every `interval` until the job
    /// ends, because a lost peer is the only sign of a restart that an older robot gives.
    func begin(_ jobID: String, every interval: Duration, isOpen: @escaping @Sendable () async -> Bool) {
        if record == nil {
            record = Record()
        }
        record?.jobID = jobID
        watching?.cancel()
        // A job that failed before its ack is over: nothing is left to watch for.
        guard record?.end == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                guard await (try? Task.sleep(for: interval)) != nil else { return }
                guard await isOpen() else {
                    await self?.channelLost()
                    return
                }
            }
        }
    }

    /// Whether the ledger asks the channel if it is still open. For the tests.
    var isWatching: Bool {
        watching != nil
    }

    /// The job's log so far, then live, then its end. Ends at once for a job that is
    /// over, and for one this ledger does not know.
    func log(of jobID: String) -> AsyncStream<JobLogEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: JobLogEvent.self)
        guard let record, record.jobID == jobID else {
            continuation.yield(.closed)
            continuation.finish()
            return stream
        }
        for line in record.lines {
            continuation.yield(.line(line))
        }
        if let end = record.end {
            continuation.yield(.status(end))
            continuation.yield(.closed)
            continuation.finish()
            return stream
        }
        if record.lostChannel, !record.heardSinceLoss {
            continuation.yield(.closed)
            continuation.finish()
            return stream
        }
        let id = UUID()
        followers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.dropFollower(id) }
        }
        return stream
    }

    /// What the relay knows about the job. Throws `.closed` when the channel ended or lost
    /// its peer since the job began and the robot has said nothing since: that is the
    /// restart, which `SystemUpdateModel` reads as the ordinary end of an update.
    func job(_ jobID: String) throws -> DaemonJob {
        guard let record, record.jobID == jobID else {
            throw ReachyKitError.daemonRefused(statusCode: 404, detail: "This device knows no such update.")
        }
        if let end = record.end {
            return DaemonJob(command: "update", status: end, logs: record.lines)
        }
        if record.lostChannel, !record.heardSinceLoss {
            throw RemoteControlChannel.Failure.closed
        }
        return DaemonJob(command: "update", status: .inProgress, logs: record.lines)
    }

    /// The channel lost its peer: a gap that a restart makes, and a network drop too.
    func channelLost() async {
        await lose("The data channel lost its peer during the update. The robot restarts.")
    }

    // MARK: - Frames

    private func receive(_ frame: Data) async {
        guard var current = record,
              let progress = try? JSONCodec.daemon.decode(Progress.self, from: frame)
        else { return }
        if current.lostChannel {
            current.heardSinceLoss = true
        }
        if let line = progress.line {
            current.lines.append(line)
            yield(.line(line))
        }
        if progress.status == .failed, let error = progress.error {
            current.lines.append(error)
            yield(.line(error))
        }
        if progress.status.isTerminal {
            current.end = progress.status
            stopWatching()
            yield(.status(progress.status))
            finishFollowers()
        }
        record = current
        if progress.status == .failed {
            await note("The robot reported that the update failed: \(progress.error ?? "no reason given").")
        }
    }

    private func channelEnded() async {
        listening = nil
        await lose("The data channel closed during the update. The robot restarts.")
    }

    /// A second loss counts only when the robot spoke after the first one.
    private func lose(_ words: String) async {
        stopWatching()
        guard var current = record, current.jobID != nil, current.end == nil,
              !current.lostChannel || current.heardSinceLoss
        else { return }
        current.lostChannel = true
        current.heardSinceLoss = false
        record = current
        finishFollowers()
        await note(words)
    }

    private func stopWatching() {
        watching?.cancel()
        watching = nil
    }

    private func yield(_ event: JobLogEvent) {
        for continuation in followers.values {
            continuation.yield(event)
        }
    }

    /// `.closed` and the end of every stream: the model then asks `job(_:)` how it ended.
    private func finishFollowers() {
        let ending = followers.values
        followers = [:]
        for continuation in ending {
            continuation.yield(.closed)
            continuation.finish()
        }
    }

    private func dropFollower(_ id: UUID) {
        followers[id] = nil
    }

    /// `UpdateProgressMsg` in `io/protocol.py`.
    private struct Progress: Decodable {
        let status: DaemonJob.Status
        let line: String?
        let error: String?
    }
}

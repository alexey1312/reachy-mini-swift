import Foundation
@testable import ReachyKit
import ReachyTestSupport
import Testing

/// The edges of an update over the relay: a start with no peer, a second start, and a
/// job that ends before its ack.
extension RemoteRobotUpdateTests {
    /// A send that waited for the next peer could go out after this device reported a
    /// failure, and the robot would then install and restart with nobody following it.
    @Test("a start with no peer is refused at once and never sent")
    func refusesAStartWithNoPeer() async {
        let channel = Self.channel()
        let connection = connection(channel)
        channel.losePeer()

        await #expect(throws: RemoteControlChannel.Failure.closed) {
            _ = try await connection.startUpdate(preRelease: false)
        }
        #expect(!channel.sent.contains { $0.contains("start_update") })
    }

    /// The robot runs one update at a time and refuses a second start. That refusal
    /// must not take the record of the first job, whose frames and end still come.
    @Test("a refused second start leaves the first job's record")
    func aSecondStartKeepsTheFirstJob() async throws {
        let channel = Self.channel()
        let connection = connection(channel)
        let jobID = try await connection.startUpdate(preRelease: false)

        channel.setReply(#"{"error": "Update already in progress", "command": "start_update"}"#, for: "start_update")
        await #expect(throws: RemoteControlChannel.Failure.robot("Update already in progress")) {
            _ = try await connection.startUpdate(preRelease: false)
        }
        #expect(try await connection.updateInfo(jobID: jobID).status == .inProgress)

        channel.emit(#"{"type": "update_progress", "status": "failed", "error": "pip install failed"}"#)
        await waitUntil("the first job ends") {
            await (try? connection.updateInfo(jobID: jobID).status) == .failed
        }
    }

    /// A fast failure can arrive before the ack. The job is then over, and nothing is
    /// left to ask the channel about once a second.
    @Test("a job that failed before its ack starts no watch")
    func aFailureBeforeTheAckStartsNoWatch() async throws {
        let log = RelayUpdateNoteLog()
        let channel = Self.channel(start: nil)
        let connection = connection(channel, log: log)

        async let started = connection.startUpdate(preRelease: false)
        await waitUntil("start_update is sent") { channel.sent.contains { $0.contains("start_update") } }
        channel.emit(#"{"type": "update_progress", "status": "failed", "error": "pip install failed"}"#)
        await waitUntil("the failure is recorded") { await log.notes.contains { $0.contains("pip install failed") } }
        channel.emit(Self.accepted)
        let jobID = try await started

        #expect(try await connection.updateInfo(jobID: jobID).status == .failed)
        #expect(await !connection.updates.isWatching)
    }
}

private func waitUntil(
    _ description: String,
    timeout: Duration = .seconds(10),
    _ condition: () async -> Bool,
    sourceLocation: SourceLocation = #_sourceLocation
) async {
    let deadline = ContinuousClock.now.advanced(by: timeout)
    while ContinuousClock.now < deadline {
        if await condition() {
            return
        }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out waiting until \(description)", sourceLocation: sourceLocation)
}

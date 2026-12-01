import Foundation
import os
import ReachyKit

/// Signaling that records each hang-up under a lock, so a test can read it at once,
/// with no suspension between the call it checks and the check.
///
/// `ScriptedSignaling` is an actor, and reading it suspends the test — which lets the
/// session's own hang-up task run first and hides a hang-up that was not waited for.
/// `delay` holds every hang-up that long before it is recorded, for a carrier that is slow.
final class HangUpRecorder: RobotSignaling {
    private let recorded = OSAllocatedUnfairLock(initialState: [SignalingHangUp]())
    private let delay: Duration
    /// Every subscription's continuation, held so that each stream stays open and says nothing.
    private let open = OSAllocatedUnfairLock(initialState: [AsyncStream<SignalingEvent>.Continuation]())

    init(delay: Duration = .zero) {
        self.delay = delay
    }

    var hangUps: [SignalingHangUp] {
        recorded.withLock { $0 }
    }

    func events() async -> AsyncStream<SignalingEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: SignalingEvent.self)
        open.withLock { $0.append(continuation) }
        return stream
    }

    func send(answerSDP _: String) async {}

    func send(candidate _: String, sdpMLineIndex _: Int32, sdpMid _: String?) async {}

    func disconnect(_ hangUp: SignalingHangUp) async {
        if delay > .zero {
            try? await Task.sleep(for: delay)
        }
        recorded.withLock { $0.append(hangUp) }
    }
}

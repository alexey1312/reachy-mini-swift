import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// A state socket that has its frames ready before the reader asks, and then goes quiet.
private final class PreloadedStream: RobotStateStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private let frames: [RobotStateFrame]
    private var continuation: AsyncStream<StateStreamUpdate>.Continuation?
    private var options: StateStreamOptions?

    init(_ frames: RobotStateFrame...) {
        self.frames = frames
    }

    var askedFor: StateStreamOptions? {
        lock.withLock { options }
    }

    func updates(_ options: StateStreamOptions) -> AsyncStream<StateStreamUpdate> {
        let (stream, continuation) = AsyncStream.makeStream(of: StateStreamUpdate.self)
        for frame in frames {
            continuation.yield(StateStreamUpdate(frame: frame))
        }
        lock.withLock {
            // Held, because a stream whose continuation is gone ends instead of going quiet.
            self.continuation = continuation
            self.options = options
        }
        return stream
    }
}

/// The first run's pose on the LAN (#169): one frame off the daemon's socket per ask,
/// with the voice the robot heard joined onto it.
@MainActor
@Suite("First run state reader", .timeLimit(.minutes(1)))
struct FirstRunStateReaderTests {
    /// For an ask that has to succeed. The production budget is two seconds, and on a
    /// loaded runner the main actor stood still for longer than that: every test here
    /// failed with `.notConnected`.
    private static let room: Duration = .seconds(30)

    @Test("asks the socket for the motors and the voice, and nothing it does not read")
    func asksForWhatTheChecksRead() async throws {
        let stream = PreloadedStream(RobotStateFrame(headJoints: Array(repeating: 0, count: 7), antennas: [0, 0]))
        let reader = FirstRunStateReader(stream: stream)

        _ = try await reader.next(within: Self.room)

        let options = try #require(stream.askedFor)
        #expect(options.headJoints == true)
        #expect(options.antennaPositions == true)
        #expect(options.directionOfArrival == true)
        #expect(options.headPose == false)
    }

    @Test("a frame carries the motors and the voice together")
    func joinsTheVoiceOntoTheFrame() async throws {
        let joints = [0, -0.17, 0.84, -0.12, 0.09, -0.81, 0.18]
        let reader = FirstRunStateReader(stream: PreloadedStream(RobotStateFrame(
            headJoints: joints,
            antennas: [-3.05, 3.05],
            directionOfArrival: .init(angle: 1.2, speechDetected: true)
        )))

        let frame = try #require(try await reader.next(within: Self.room))

        #expect(frame.headJoints == joints)
        #expect(frame.antennas == [-3.05, 3.05])
        #expect(frame.directionOfArrival?.speechDetected == true)
    }

    /// Answering the same frame twice would let a socket that went quiet look alive
    /// for ever — the checks would go on concluding from a robot nobody is reading.
    ///
    /// The second ask can only run out, so its budget is short and no load changes it.
    @Test("a second ask waits for a newer frame, and a silent socket fails it")
    func waitsForANewerFrame() async throws {
        let stream = PreloadedStream(RobotStateFrame(headJoints: Array(repeating: 0, count: 7), antennas: [0, 0]))
        let reader = FirstRunStateReader(stream: stream)

        _ = try await reader.next(within: Self.room)

        await #expect(throws: (any Error).self) {
            try await reader.next(within: .milliseconds(200))
        }
    }
}

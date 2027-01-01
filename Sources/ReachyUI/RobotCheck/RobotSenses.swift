import Foundation
import ReachyKit
import ReachyScene

// What the first run and the robot check both read from the robot: where a limp robot
// lies, and if its microphones hear a voice. One implementation, because two would answer
// the same robot in two ways.

/// Where the sleep-position check stands. Separate from the reading itself, so the absence
/// of the first frame is not mistaken for a daemon that has no such field.
enum SleepPoseCheck: Equatable {
    case reading
    case checked(SleepPosition.Reading)

    /// Out of position is the one reading that holds the wake-up.
    var allowsWake: Bool {
        switch self {
        case .reading, .checked(.outOfPosition): false
        case .checked: true
        }
    }
}

enum RobotHearing: Equatable {
    case listening
    case heard
    /// The robot reports no direction of arrival: no array, or firmware below the 2.1.0
    /// that the daemon needs to read one. Nothing here can tell that it heard anything.
    case unsupported
}

@MainActor
enum RobotSenses {
    typealias ReadPose = @MainActor () async throws -> RobotStateFrame?

    /// Frames in a row with speech in them before the robot counts as having heard.
    static let speechFrames = 2
    /// Frames with no direction at all before the check gives up on the field.
    static let silentFrames = 4
    /// Failed pose reads before the check stops holding the wake-up.
    static let unreadableFrames = 3

    /// Listens until the robot reports speech twice in a row, or until it has shown that it
    /// reports no direction at all. A read that fails says nothing either way.
    /// `.listening` is the answer of a cancelled task.
    static func listen(readPose: ReadPose?, pollInterval: Duration) async -> RobotHearing {
        guard let readPose else { return .unsupported }
        var speech = 0
        var silent = 0
        while !Task.isCancelled {
            if let frame = try? await readPose() {
                if let direction = frame.directionOfArrival {
                    silent = 0
                    speech = direction.speechDetected ? speech + 1 : 0
                    if speech >= speechFrames {
                        return .heard
                    }
                } else {
                    silent += 1
                    if silent >= silentFrames {
                        return .unsupported
                    }
                }
            }
            try? await Task.sleep(for: pollInterval)
        }
        return .listening
    }

    /// Reads the motors of a limp robot while `isNeeded` holds and hands on each answer. A
    /// read that fails keeps the last answer, unless there never was one: then the check
    /// stops holding the wake-up.
    static func watchSleepPose(
        readPose: ReadPose?,
        pollInterval: Duration,
        while isNeeded: @MainActor () -> Bool,
        update: @MainActor (SleepPoseCheck) -> Void
    ) async {
        var last = SleepPoseCheck.reading
        var failures = 0
        while !Task.isCancelled, isNeeded() {
            do {
                let frame = try await readPose?()
                last = .checked(SleepPosition.reading(
                    headJoints: frame?.headJoints,
                    antennas: frame?.antennas,
                    wasInPosition: last == .checked(.inPosition)
                ))
                update(last)
                failures = 0
            } catch {
                failures += 1
                if last == .reading, failures >= unreadableFrames {
                    last = .checked(.unavailable)
                    update(last)
                }
            }
            guard readPose != nil else { return }
            try? await Task.sleep(for: pollInterval)
        }
    }

    /// One pose per ask, motor by motor, and a twin on the same source. `nil` where the
    /// link has none.
    ///
    /// On the LAN the pose comes off the daemon's own socket, which pushes it. Over the
    /// relay the connection polls it. The twin is not the viewport's: the relay's pose
    /// channel hands its frames to one reader, and the viewport takes it when the shell
    /// is on screen.
    static func source(
        for session: RobotSession, connection: RemoteRobotConnection?
    ) -> (readPose: ReadPose, makeTwin: @MainActor () -> RobotSceneModel)? {
        if case let .lan(address) = session.link, let stream = try? RobotStateStream(address: address) {
            let reader = FirstRunStateReader(stream: stream)
            return (
                { try await reader.next() },
                { RobotSceneModel(stream: stream, client: BundledGeometryClient()) }
            )
        }
        guard let connection else { return nil }
        return (
            { try await connection.stateFrame() },
            // Five frames a second is plenty to watch a head laid down by hand, with the
            // check polling beside it over the same channel.
            {
                RobotSceneModel(
                    stream: RemoteStateStream(connection: connection, maximumFrequency: 5),
                    client: BundledGeometryClient()
                )
            }
        )
    }
}

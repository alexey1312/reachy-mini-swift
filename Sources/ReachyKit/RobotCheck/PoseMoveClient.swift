import Foundation

/// A transport that can walk the robot to a pose and name that walk.
///
/// A capability of its own, for the reason `ReachyKit/AGENTS.md` gives: the robot check
/// asks for it, and a transport without it makes the motor step "not checked".
/// The daemon plans the walk and applies its limits. Nothing here reaches a motor.
public protocol PoseMoveClient: Sendable {
    func gotoPose(_ target: TeleopTarget, duration: TimeInterval) async throws -> String
}

extension RobotConnection: PoseMoveClient {}
extension RemoteRobotConnection: PoseMoveClient {}

public extension TeleopTarget {
    /// The daemon's own zero pose: the head level, and the antennas 10° off vertical
    /// (`INIT_ANTENNAS_JOINT_POSITIONS`).
    static let zeroPose = TeleopTarget(
        antennaLeft: RobotConnection.zeroAntennas[1],
        antennaRight: RobotConnection.zeroAntennas[0]
    )
}

#if DEBUG
    /// A preview draws the step that a robot offers, and there is no robot to move.
    extension PreviewRobotClient: PoseMoveClient {
        public func gotoPose(_: TeleopTarget, duration _: TimeInterval) async throws -> String {
            throw ReachyKitError.notConnected
        }
    }
#endif

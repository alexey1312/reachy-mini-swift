import Foundation
import simd

/// A transport that can say once where the robot's head is, so a teleop surface can
/// start from there rather than from neutral.
///
/// A capability of its own rather than a throwing default on `RobotAPIClient`, for
/// the reason `ReachyKit/AGENTS.md` gives: a client that cannot read the pose is
/// asked nothing, `RobotSession.currentPose()` answers nil, and the surface starts at
/// neutral, as every surface did before this existed. Public so the in-app simulator
/// can answer with its own pose.
public protocol TeleopPoseReading: Sendable {
    func teleopPose() async throws -> TeleopTarget?
}

extension RobotConnection: TeleopPoseReading {
    public func teleopPose() async throws -> TeleopTarget? {
        try await stateFrame().flatMap(TeleopTarget.init(pose:))
    }
}

extension RemoteRobotConnection: TeleopPoseReading {
    public func teleopPose() async throws -> TeleopTarget? {
        try await stateFrame().flatMap(TeleopTarget.init(pose:))
    }
}

public extension TeleopTarget {
    /// The pose a reading reports, as a target that holds it.
    ///
    /// **The frames agree, so nothing is composed here.** The daemon reports
    /// `head_pose` from the base, the frame `ws/set_target` takes it in, so the
    /// reading's yaw is already the world yaw `TeleopTarget.yaw` carries — the body's
    /// turn included. `TeleopDriver` takes the head's own angle back out as
    /// `yaw − bodyYaw`. A matrix is read as `Rz(yaw)·Ry(pitch)·Rx(roll)`, the
    /// daemon's `from_euler("xyz", …)`.
    ///
    /// Nil without a head pose, which is a robot whose backend is down rather than a
    /// head at neutral. An absent body yaw or antenna pair reads as zero.
    init?(pose frame: RobotStateFrame) {
        guard let head = frame.headPose else { return nil }
        let antennas = frame.antennas.flatMap { $0.count >= 2 ? $0 : nil }
        // `[right, left]`, the order a target sends them (`RobotStateFrame.antennas`).
        let right = antennas?[0] ?? 0
        let left = antennas?[1] ?? 0
        let bodyYaw = frame.bodyYaw ?? 0
        switch head {
        case let .euler(x, y, z, roll, pitch, yaw):
            self.init(
                x: x, y: y, z: z, roll: roll, pitch: pitch, yaw: yaw,
                bodyYaw: bodyYaw, antennaLeft: left, antennaRight: right
            )
        case .matrix:
            guard let pose = head.transform else { return nil }
            let first = pose.columns.0
            self.init(
                x: pose.columns.3.x, y: pose.columns.3.y, z: pose.columns.3.z,
                roll: atan2(pose.columns.1.z, pose.columns.2.z),
                pitch: asin(min(max(-first.z, -1), 1)),
                yaw: atan2(first.y, first.x),
                bodyYaw: bodyYaw, antennaLeft: left, antennaRight: right
            )
        }
    }
}

public extension RobotSession {
    /// Why a teleop surface must not drive now.
    enum TeleopHold: Equatable, Sendable {
        /// The robot wakes, sleeps, or starts or stops its backend. A stream of targets
        /// just after the motors come on can take the daemon down
        /// (pollen-robotics/reachy_mini#1430), and a sleep puts the head down anyway.
        case powerTransition(PowerTransition)
        /// A recorded move plays, or is being stopped. The daemon ignores every target
        /// while it runs, so a pad that moved would only pretend.
        case move
        /// The robot walks back to its zero pose, a move task like any other.
        case recentring
    }

    /// What holds the teleop surfaces back, or nil while they may drive.
    ///
    /// The same shape as `MovesModel.rowsAreEnabled`, without the asleep half: a
    /// sleeping robot already has a banner of its own on every surface that drives.
    var teleopHold: TeleopHold? {
        if let powerTransition {
            return .powerTransition(powerTransition)
        }
        switch moveActivity {
        case .playing, .stopping: return .move
        case .recentring: return .recentring
        case nil: return nil
        }
    }

    var teleopMayDrive: Bool {
        teleopHold == nil
    }

    /// Where the head is now, as a target that holds it, or nil where the transport
    /// cannot say — one `GET /api/state/full` on the LAN, one `get_state` over the
    /// relay, the model's own pose in the simulator.
    ///
    /// Nil is not an error anybody acts on: the surface starts at neutral, as it did
    /// before. The failure goes to the log through `message(for:)`.
    func currentPose() async -> TeleopTarget? {
        guard let reader = client as? any TeleopPoseReading else { return nil }
        do {
            return try await reader.teleopPose()
        } catch {
            _ = Self.message(for: error)
            return nil
        }
    }

    /// Stops the app that holds the robot so a teleop surface can drive, and waits
    /// until the daemon stops naming it.
    ///
    /// The wait is `releaseRunningApp`'s, for its reason: a 200 from the stop is not
    /// the app letting go, and from 1.14.0 the daemon returns the head to zero before
    /// it clears the slot. Targets sent into that would fight the lift.
    ///
    /// **Taking the robot is the reader's power decision**, so a wake this session made
    /// for the app is no longer owed a sleep. Without that, the parking after the stop
    /// would put the robot to sleep under the pad the reader asked to drive. A daemon
    /// from 1.10 to 1.13 on the LAN still puts it to sleep by itself after a stop
    /// (`daemonParksAfterRequestedStop`), and the surfaces stand down for that
    /// transition like any other.
    ///
    /// **`name` is the app the reader agreed to stop.** Another device can replace that
    /// app while the question is open, and the daemon's stop names no app. So the
    /// daemon is read again first, and an app with another name is not stopped.
    ///
    /// Throws the stop's own refusal, and then the promise to sleep the robot stays:
    /// the app still runs, and its end is still owed that sleep.
    /// Answers whether the slot was seen clear.
    @discardableResult
    func takeRobotFromApp(named name: String? = nil) async throws -> Bool {
        guard runningApp?.isBusy == true else { return true }
        let attempt = connectionAttemptID
        try await refreshCurrentApp()
        guard isAttemptLive(attempt) else { return false }
        guard let running = runningApp, running.isBusy else { return true }
        guard name == nil || running.app.name == name else { return false }
        let owner = appLifecycle.wakeOwner
        appLifecycle.releaseWakeOwnership()
        do {
            try await stopCurrentApp()
        } catch {
            if let owner, appLifecycle.wakeOwner == nil, runningApp?.app.name == owner {
                appLifecycle.claimWakeOwnership(of: owner)
            }
            throw error
        }
        return await waitForRunningAppToStop()
    }
}

import Foundation

/// The motions of the robot check (`RobotCheckPlan`), each one seen to its end.
///
/// Nothing here stops an app, a dance or another device. A robot that something else
/// holds gets no motion, and the answer names the holder. That is stricter than `sleep()`,
/// which stops an app first: nobody asked the check to do that.
public extension RobotSession {
    /// How long a check walk can outlast its own duration before the check stops waiting.
    static let checkWalkGrace: Duration = .seconds(5)

    /// Names the connection that a check began on. A check that outlives it must not send
    /// the way back to another robot.
    var robotCheckConnection: UUID {
        connectionAttemptID
    }

    /// What names this robot, its network place or another robot of this owner. The journal
    /// in a report can be about any of them, and a report carries none
    /// (``RobotCheckReport``).
    var namesToRedact: [String] {
        var values = [
            connectedIdentity?.name, connectedIdentity?.hardwareID, lastStatus?.robotName,
            lastStatus?.hardwareId, lastStatus?.wlanIp, address?.host,
        ].compactMap(\.self)
        for robot in knownRobots.all {
            values += [robot.name, robot.key, robot.address.host].compactMap(\.self)
        }
        return values
    }

    /// Why the robot cannot take a motion of the check now, or `nil` when it can.
    ///
    /// A sleeping robot is not an obstacle: the check wakes it.
    var robotCheckObstacle: RobotCheckPlan.Reason? {
        guard case .connected = phase else { return .connectionLost }
        guard isBackendRunning else { return .robotOff }
        guard runningApp?.isBusy != true else { return .appRunning }
        guard teleopHold == nil, !isStartingMove else { return .robotBusy }
        return nil
    }

    /// Wakes the robot for the check. The pose check before it is the screen's.
    func wakeForCheck() async -> RobotCheckPlan.Outcome {
        if let obstacle = await freshCheckObstacle() { return .refused(obstacle) }
        let attemptID = connectionAttemptID
        await wake()
        guard connectionAttemptID == attemptID else { return .failed(.connectionLost) }
        return isAwake ? .done(reading: nil) : .failed(.refused)
    }

    /// Puts a robot that the check woke to sleep again.
    func sleepAfterCheck() async -> RobotCheckPlan.Outcome {
        if let obstacle = await freshCheckObstacle() { return .refused(obstacle) }
        guard isAwake else { return .done(reading: nil) }
        let attemptID = connectionAttemptID
        await sleep()
        guard connectionAttemptID == attemptID else { return .failed(.connectionLost) }
        // `sleep()` leaves the status to the next poll, and the report cannot wait for it.
        if let settled = try? await client?.daemonStatus(), connectionAttemptID == attemptID {
            lastStatus = settled
        }
        return isAwake ? .failed(.refused) : .done(reading: nil)
    }

    /// Walks the robot to a pose and waits until the daemon no longer runs the walk.
    ///
    /// The walk shows as `.recentring` while it runs, so each surface that moves the robot
    /// stands down as it does for a parking, and a dance that somebody starts ends it.
    func walkForCheck(to target: TeleopTarget, duration: TimeInterval) async -> RobotCheckPlan.Outcome {
        let attemptID = connectionAttemptID
        let moves: any MovePlaybackClient, walker: any PoseMoveClient
        switch await clearedToWalk() {
        case let .success(clients): (moves, walker) = clients
        case let .failure(refusal): return .refused(refusal.reason)
        }

        let pending = MoveActivity.recentring(uuid: nil)
        moveActivity = pending
        do {
            let uuid = try await walker.gotoPose(target, duration: duration)
            guard connectionAttemptID == attemptID else { return .failed(.connectionLost) }
            guard moveActivity == pending else { return .failed(.robotBusy) }
            let walk = MoveActivity.recentring(uuid: uuid)
            moveActivity = walk
            return await follow(walk, uuid: uuid, client: moves, attemptID: attemptID, duration: duration)
        } catch {
            guard connectionAttemptID == attemptID else { return .failed(.connectionLost) }
            if moveActivity == pending {
                moveActivity = nil
            }
            if case ReachyKitError.moveBusy = error {
                return .refused(.robotBusy)
            }
            _ = Self.message(for: error)
            // A reply that did not come is not a refusal: the robot can be on its way.
            return .failed(Self.isTimeout(error) ? .connectionLost : .refused)
        }
    }
}

private extension RobotSession {
    struct Refusal: Error {
        let reason: RobotCheckPlan.Reason
    }

    /// Everything that must hold before a walk is sent, with the clients that send it.
    func clearedToWalk() async -> Result<(any MovePlaybackClient, any PoseMoveClient), Refusal> {
        let attemptID = connectionAttemptID
        if let obstacle = await freshCheckObstacle() { return .failure(.init(reason: obstacle)) }
        guard isAwake else { return .failure(.init(reason: .asleep)) }
        guard let moves = movesClient, let walker = client as? any PoseMoveClient else {
            return .failure(.init(reason: .refused))
        }
        // A dance of another device is on no property of this session.
        guard let running = try? await moves.runningMoveUUIDs(), connectionAttemptID == attemptID else {
            return .failure(.init(reason: .connectionLost))
        }
        guard running.isEmpty, robotCheckObstacle == nil else { return .failure(.init(reason: .robotBusy)) }
        return .success((moves, walker))
    }

    /// Reads the app slot again first. The last poll can be seconds old, and an app that
    /// another device started is a robot that this check must not move.
    func freshCheckObstacle() async -> RobotCheckPlan.Reason? {
        try? await refreshCurrentApp()
        return robotCheckObstacle
    }

    /// Waits for the daemon's own list, as `waitForMoveToFinish` does. It is not that
    /// method, because that one reads a wait that ran out as an end.
    func follow(
        _ walk: MoveActivity, uuid: String, client: any MovePlaybackClient, attemptID: UUID, duration: TimeInterval
    ) async -> RobotCheckPlan.Outcome {
        let deadline = ContinuousClock.now + .seconds(duration) + Self.checkWalkGrace
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: configuration.movePollInterval)
            guard connectionAttemptID == attemptID else { return .failed(.connectionLost) }
            guard moveActivity == walk else { return .failed(.robotBusy) }
            guard let running = try? await client.runningMoveUUIDs() else { continue }
            guard connectionAttemptID == attemptID else { return .failed(.connectionLost) }
            guard moveActivity == walk else { return .failed(.robotBusy) }
            if !running.contains(uuid) {
                moveActivity = nil
                return .done(reading: nil)
            }
        }
        moveActivity = nil
        return .failed(.connectionLost)
    }
}

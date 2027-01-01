import Foundation
import ReachyKit

/// One robot picked off the remote list, assembled into something a
/// `RobotSession` can be handed.
///
/// Four pieces that only fit together here, because this is the one module that
/// sees both halves: the relay carries signaling (`ReachyKit`), the peer
/// connection carries the session (`ReachyMedia`), its data channel carries the
/// commands, and `RemoteRobotConnection` dresses those as the daemon API.
///
/// The camera comes for free — it is the same peer connection. The 3D scene does
/// not: it is built from URDF and STL served over the daemon's HTTP API, which is
/// exactly what a remote session cannot reach.
///
/// Untested, like the rest of this module: every piece below the relay needs a
/// live peer connection. The pieces either side of it are covered —
/// `CentralSignalingTransport` against stubbed HTTP, `RemoteRobotConnection`
/// against a scripted channel.
@MainActor
public final class RemoteRobotLink {
    /// Also the video: one peer connection carries both.
    public let camera: CameraSession
    /// Hand this to `RobotSession.connect(using:)`.
    public let client: RemoteRobotConnection

    public convenience init(robot: CentralRobot, relay: CentralRelayClient) {
        self.init(
            camera: CameraSession(
                signaling: CentralSignalingTransport(
                    relay: relay,
                    robotPeerID: robot.peerID,
                    robotIdentity: robot.meta?.installID ?? robot.meta?.hardwareID
                )
            ),
            // Central knows the robot's name and the channel does not, so the
            // listing the user picked from is where it comes from.
            robotName: robot.displayName,
            // And whether it is a Wireless, which decides the update over the relay.
            transport: robot.transport
        )
    }

    /// The same pieces for a robot on this network: its own signaling socket on
    /// :8443 in place of central.
    ///
    /// The robot's media server builds the `data` channel for every peer, whichever
    /// signaling it arrived through, and hands its messages to the same
    /// `process_command` the relay reaches — so the commands this link speaks are the
    /// relay's, word for word. The LAN has the daemon's HTTP API for nearly all of
    /// them; what it does not have is the first wake-up flag, and that is what this
    /// exists for (#169).
    public convenience init(address: RobotAddress) throws {
        try self.init(camera: CameraSession(address: address), robotName: nil, transport: nil)
    }

    /// The camera's recovery is what the client's update waits on: after the robot restarts
    /// to finish an update, the probes go on past their limit until the robot is back
    /// (`CameraSession.extendRecovery(for:)`). This is the one place that holds both.
    private init(camera: CameraSession, robotName: String?, transport: CentralRobot.Transport?) {
        self.camera = camera
        client = RemoteRobotConnection(
            channel: camera.dataChannel,
            robotName: robotName,
            transport: transport,
            updateSupport: RelayUpdateSupport(expectRestart: { [weak camera] budget in
                await camera?.extendRecovery(for: budget)
            })
        )
    }

    /// Opens the relay stream and asks central for a session. Nothing reaches the
    /// robot until this runs — `RemoteRobotConnection` will simply wait on a
    /// channel that has not been opened yet.
    public func start() {
        camera.start()
    }

    public func stop() {
        camera.stop()
    }

    /// Back in the foreground: one `get_version` over the data channel, and a redial when
    /// the robot stays silent for the reply budget (`CameraSession.confirmLink(asking:)`).
    public func confirmLink() async {
        await camera.confirmLink { [client] in await client.answersOverDataChannel() }
    }

    /// The app is about to end: the `client_stop` hang-up, sent before it does, within a
    /// short bound (`CameraSession.hangUpBeforeTermination(within:)`).
    public func hangUpBeforeTermination() {
        camera.hangUpBeforeTermination()
    }

    /// Waits for the data channel to open, and says whether it did in time.
    ///
    /// A command sent before then is not refused — it waits out the channel's opening
    /// budget, thirty seconds — so a caller that would rather not hold anything that
    /// long asks this first.
    public func waitUntilOpen(within deadline: Duration) async -> Bool {
        await camera.waitUntilControlOpens(within: deadline)
    }
}

public extension CameraSession {
    /// Waits for ``dataChannel`` to open, and says whether it did in time.
    func waitUntilControlOpens(within deadline: Duration) async -> Bool {
        let end = ContinuousClock.now + deadline
        while !dataChannel.isOpen {
            guard ContinuousClock.now < end, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }
}

#if DEBUG
    public extension RemoteRobotLink {
        /// A link around a camera that is already in some phase, for the one state
        /// only a live relay session can otherwise reach: the root view holds this
        /// as `@State`, so without a seam every preview of a remote robot renders
        /// "No live view" — the very bug this was written to fix.
        ///
        /// Inert, like `CameraSession.preview`: nothing is negotiated until
        /// `start()`, which no preview calls.
        static func preview(camera: CameraSession = .preview(.waitingForProducer)) -> RemoteRobotLink {
            RemoteRobotLink(camera: camera, robotName: "Reachy Mini", transport: .wifi)
        }
    }
#endif

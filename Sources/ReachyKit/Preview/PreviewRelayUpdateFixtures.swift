#if DEBUG
    import Foundation

    /// A relayed robot that can be asked about its own update, as a preview fixture.
    ///
    /// The settings card and the update gate test the client for `RelayDaemonUpdateClient`
    /// and read `isWirelessRobot`, so a preview of either over the relay needs a client
    /// that conforms. Everything is inert: the screens are handed a model that is already
    /// in its state, and nothing here may send a command or wait for a robot.
    public struct PreviewRelayUpdateClient: RobotAPIClient, RelayDaemonUpdateClient {
        public var identity: RobotIdentity
        public var status: Components.Schemas.DaemonStatus
        public var isWirelessRobot: Bool

        public init(
            identity: RobotIdentity = .preview,
            status: Components.Schemas.DaemonStatus = .preview(wirelessVersion: false),
            isWirelessRobot: Bool = true
        ) {
            self.identity = identity
            self.status = status
            self.isWirelessRobot = isWirelessRobot
        }

        public func handshake() async throws -> RobotConnection.Handshake {
            .init(identity: identity, status: status, supportsRename: false)
        }

        public func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
            status
        }

        public func wakeUp() async throws -> String {
            ""
        }

        public func gotoSleep() async throws -> String {
            ""
        }

        public func updateLog(jobID _: String) async -> AsyncStream<UpdateLogEvent> {
            AsyncStream { $0.finish() }
        }

        public func awaitReturn(within _: Duration) async -> Bool {
            false
        }

        public func noteReturn(version _: String?) async {}
    }

    public extension RobotSession {
        /// This session, as it waits for its robot to restart after an update.
        func previewReconnectingAfterUpdate() -> RobotSession {
            updateReconnectCount = 1
            return self
        }
    }
#endif

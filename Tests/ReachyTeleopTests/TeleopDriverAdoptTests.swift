import Foundation
@testable import ReachyKit
@testable import ReachyTeleop
import Testing

/// Starting from the robot's own pose rather than from neutral, and handing the visit
/// back as the surface leaves.
extension TeleopDriverTests {
    /// A head left turned by a move is world yaw 0.5 over a body at 0.3, so the head's
    /// own angle is 0.2. Adopted as 0.5 relative it would swing 0.5 off the torso the
    /// moment the body moved; adopted as 0.2 it stays where it is.
    @Test("an adopted pose is the target, with the head's own angle taken out of it")
    func adoptKeepsTheRelativeYaw() {
        let driver = TeleopDriver()
        let pose = TeleopTarget(z: 0.01, roll: 0.1, pitch: -0.2, yaw: 0.5, bodyYaw: 0.3, antennaLeft: 0.4)
        driver.adopt(pose)

        #expect(driver.target == pose)
        // The body carries the head by the same angle: 0.2 of its own on top of 0.4.
        driver.bodyYaw = 0.4
        #expect(abs(driver.target.yaw - 0.6) < 1e-12)
        // And a release lines the head up with the body, not with the room.
        driver.apply(.zero)
        #expect(abs(driver.target.yaw - 0.4) < 1e-12)
    }

    /// The composition rule, end to end: a reading reports the head from the base, the
    /// driver keeps that world yaw as it comes and composes the next deflection onto the
    /// body's angle, as it does for a body it turned itself.
    @Test("a reading's head yaw is world yaw, and the next deflection composes onto the body")
    func readingComposesWithTheBody() throws {
        let frame = RobotStateFrame(
            bodyYaw: 0.3,
            antennas: [-0.2, 0.15],
            headPose: .euler(x: 0, y: 0, z: 0, roll: 0, pitch: 0, yaw: 0.5)
        )
        let driver = TeleopDriver()
        try driver.adopt(#require(TeleopTarget(pose: frame)))

        #expect(driver.target.yaw == 0.5)
        #expect(driver.target.bodyYaw == 0.3)
        #expect(driver.target.antennaRight == -0.2)
        #expect(driver.target.antennaLeft == 0.15)
        let deflection = JoystickDeflection(x: driver.mapping.rotationThreshold / 2)
        driver.apply(deflection)
        #expect(abs(driver.target.yaw - (0.3 + driver.mapping.headYaw(deflection))) < 1e-12)
    }

    /// `x` and `y` are world-frame and this driver never drives them, so it holds them
    /// at zero; the channel takes the measured pair, so the first push walks them back.
    @Test("adopting hands the channel the whole pose and keeps x and y off the target")
    func adoptHandsTheChannelTheWholePose() async throws {
        let driver = TeleopDriver()
        let channel = ChannelSpy()
        try driver.start { channel }
        // The seed first: this spy is no actor, so two calls in flight could cross.
        await waitUntil(!channel.adopted.isEmpty)
        let pose = TeleopTarget(x: 0.004, y: -0.003, z: 0.01, yaw: 0.2)

        driver.adopt(pose)
        await waitUntil(channel.adopted.count >= 2)

        #expect(channel.adopted.last == pose)
        #expect(driver.target == TeleopTarget(z: 0.01, yaw: 0.2))
        driver.stop()
    }

    /// Taking the pose the robot already has moves nothing, so it is neither sent nor
    /// counted: leaving after only looking must not park the robot.
    @Test("adopting sends nothing and is not driving; a deflection is both")
    func adoptIsNotDriving() async throws {
        let driver = TeleopDriver()
        let channel = ChannelSpy()
        try driver.start { channel }

        driver.adopt(TeleopTarget(yaw: 0.3, bodyYaw: 0.3))
        await waitUntil(channel.adopted.count >= 2)
        #expect(channel.sent.isEmpty)
        #expect(driver.hasDriven == false)

        driver.apply(.init(y: -0.2))
        await waitUntil(!channel.sent.isEmpty)
        #expect(driver.hasDriven)
        driver.stop()
    }

    /// A pad back on screen still holds the target it left with. Walked from neutral, its
    /// first push would take the head out of neutral to get there.
    @Test("a new channel starts from the driver's own target")
    func startSeedsTheChannel() async throws {
        let driver = TeleopDriver(target: .init(yaw: 1.2, bodyYaw: 1.2))
        let channel = ChannelSpy()

        try driver.start { channel }
        await waitUntil(!channel.adopted.isEmpty)

        #expect(channel.adopted.first == TeleopTarget(yaw: 1.2, bodyYaw: 1.2))
        driver.stop()
    }

    /// The robot followed the gesture, so a pose read before it is stale.
    @Test("a gesture during the read wins over the pose")
    func gestureDuringTheReadWins() async throws {
        let driver = TeleopDriver()
        try driver.start { ChannelSpy() }
        let read = HeldRead()

        let adoption = Task { await driver.adopt(from: read.read) }
        await waitUntil(read.isReading)
        driver.apply(.init(y: -0.2))
        read.answer(TeleopTarget(yaw: 1, bodyYaw: 1))

        #expect(await adoption.value == false)
        #expect(driver.target.bodyYaw == 0)
        driver.stop()
    }

    @Test("with no gesture during the read the pose is adopted")
    func quietReadAdopts() async throws {
        let driver = TeleopDriver()
        try driver.start { ChannelSpy() }
        let read = HeldRead()

        let adoption = Task { await driver.adopt(from: read.read) }
        await waitUntil(read.isReading)
        read.answer(TeleopTarget(yaw: 1, bodyYaw: 1))

        #expect(await adoption.value)
        #expect(driver.target == TeleopTarget(yaw: 1, bodyYaw: 1))
        driver.stop()
    }

    /// The whole visit against a session: the pose is read once and adopted with nothing
    /// sent, and a surface that drove parks the robot as it leaves.
    @Test("a surface starts from the robot's pose and parks the robot it drove")
    func startsFromThePoseAndParks() async throws {
        let robot = DrivenRobot(pose: TeleopTarget(yaw: 0.5, bodyYaw: 0.3))
        let session = await robot.connectedSession()
        let driver = TeleopDriver()

        try driver.start({ try session.makeTeleop() }, session: session)
        // The seed and the pose, in whichever order they reach a spy that is no actor.
        await waitUntil(robot.channel.adopted.count >= 2)
        #expect(driver.target == TeleopTarget(yaw: 0.5, bodyYaw: 0.3))
        #expect(robot.channel.adopted.contains(TeleopTarget(yaw: 0.5, bodyYaw: 0.3)))
        #expect(robot.channel.sent.isEmpty)

        driver.apply(.init(y: -0.2))
        driver.stop()
        await waitUntil(robot.neutralCalls == 1)

        #expect(robot.neutralCalls == 1)
        session.disconnect()
    }

    /// A negative has no condition to poll, so the window after the visit closes is
    /// sampled, the way `RobotSessionStopParkingTests` samples its transitions.
    @Test("a surface that only looked parks nothing")
    func lookingParksNothing() async throws {
        let robot = DrivenRobot(pose: TeleopTarget(yaw: 0.5, bodyYaw: 0.3))
        let session = await robot.connectedSession()
        let driver = TeleopDriver()

        try driver.start({ try session.makeTeleop() }, session: session)
        await waitUntil(driver.target.bodyYaw == 0.3)
        driver.stop()
        await waitUntil(session.teleopVisits.open.isEmpty)
        for _ in 0 ..< 20 {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(robot.neutralCalls == 0)
        session.disconnect()
    }

    /// A pad disabled under a thumb cancels its drag with no end, so nothing recentres
    /// the knob, and the rotation ticker went on turning the body under the hold.
    @Test("A hold stops rotation and tells the channel to discard its goal")
    func holdStopsMotion() async throws {
        let driver = TeleopDriver()
        let channel = ChannelSpy()
        try driver.start { channel }
        driver.apply(.init(x: 1))
        #expect(driver.bodyYawRate != 0)
        driver.hold()
        #expect(driver.bodyYawRate == 0)
        await waitUntil(channel.holds > 0)
        #expect(channel.holds == 1)
        driver.stop()
    }

    @Test("Closing during startup leaves the channel closed")
    func stopDuringStartup() async throws {
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let channel = ChannelSpy {
            entered.continuation.finish()
            for await _ in release.stream {}
        }
        let driver = TeleopDriver()
        try driver.start { channel }
        for await _ in entered.stream {}
        driver.stop()
        release.continuation.finish()
        await waitUntil(channel.disconnects == 1)
        #expect(channel.disconnects == 1)
        #expect(channel.connects == 0)
    }

    /// The surface holds the driver when it stands down, as the sleep starts here.
    @Test("A failed pose read cannot reset the robot during sleep")
    func failedReadDuringSleep() async throws {
        let read = HeldRead()
        let robot = DrivenRobot(pose: nil, read: { await read.read() })
        let session = await robot.connectedSession()
        let driver = TeleopDriver()
        try driver.start({ robot.channel }, session: session)
        await waitUntil(read.isReading)
        read.answer(.init(yaw: 1))
        await waitUntil(driver.target.yaw == 1)
        let adoption = Task { await driver.readopt() }
        await waitUntil(read.isReading)
        session.powerTransition = .goingToSleep
        driver.hold()
        read.answer(nil)
        await adoption.value
        #expect(driver.target.yaw == 1)
        #expect(robot.channel.sent.isEmpty)
        driver.stop()
        session.disconnect()
    }

    private func waitUntil(_ condition: @autoclosure () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Records what reached the channel. Touched from the main actor's tasks and the
/// channel's own, so the lock is real.
final class ChannelSpy: TeleopChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var adoptedPoses: [TeleopTarget] = []
    private var sentTargets: [TeleopTarget] = []

    var adopted: [TeleopTarget] {
        lock.withLock { adoptedPoses }
    }

    var sent: [TeleopTarget] {
        lock.withLock { sentTargets }
    }

    private let beforeAdopt: @Sendable () async -> Void
    private var holdCount = 0
    private var connectCount = 0
    private var disconnectCount = 0

    /// `beforeAdopt` can hold the startup inside its first step.
    init(beforeAdopt: @escaping @Sendable () async -> Void = {}) {
        self.beforeAdopt = beforeAdopt
    }

    var holds: Int {
        lock.withLock { holdCount }
    }

    var connects: Int {
        lock.withLock { connectCount }
    }

    var disconnects: Int {
        lock.withLock { disconnectCount }
    }

    func connect() async {
        lock.withLock { connectCount += 1 }
    }

    func disconnect() async {
        lock.withLock { disconnectCount += 1 }
    }

    func hold() async {
        lock.withLock { holdCount += 1 }
    }

    func setLimiter(_: TargetSlewLimiter) async {}

    func send(_ target: TeleopTarget) async {
        lock.withLock { sentTargets.append(target) }
    }

    func adopt(_ pose: TeleopTarget) async {
        await beforeAdopt()
        lock.withLock { adoptedPoses.append(pose) }
    }
}

/// A pose read that waits until the test answers it, so a gesture can land inside it.
@MainActor
private final class HeldRead {
    private(set) var isReading = false
    private var continuation: CheckedContinuation<TeleopTarget?, Never>?

    func read() async -> TeleopTarget? {
        isReading = true
        return await withCheckedContinuation { continuation = $0 }
    }

    func answer(_ pose: TeleopTarget?) {
        isReading = false
        continuation?.resume(returning: pose)
        continuation = nil
    }
}

/// A robot that reports one pose, takes targets on a spy, and counts its parkings.
private final class DrivenRobot: RobotAPIClient, MovePlaybackClient, TeleopClient, TeleopPoseReading,
    @unchecked Sendable
{
    let channel = ChannelSpy()
    private let pose: TeleopTarget?
    /// Answers the pose in place of `pose`, so a test can hold the read open.
    private let read: (@Sendable () async -> TeleopTarget?)?
    private let lock = NSLock()
    private var neutral = 0

    init(pose: TeleopTarget?, read: (@Sendable () async -> TeleopTarget?)? = nil) {
        self.pose = pose
        self.read = read
    }

    var neutralCalls: Int {
        lock.withLock { neutral }
    }

    @MainActor
    func connectedSession() async -> RobotSession {
        var configuration = RobotSession.Configuration()
        configuration.pollInterval = .seconds(30)
        configuration.movePollInterval = .milliseconds(10)
        configuration.teleopHandOverGrace = .zero
        let session = RobotSession(configuration: configuration) { _ in self }
        await session.connect(to: RobotAddress(host: "10.0.0.9"))
        return session
    }

    func handshake() async throws -> RobotConnection.Handshake {
        .init(
            identity: RobotIdentity(hardwareID: "hw-teleop", name: "teleop", daemonVersion: "1.14.0"),
            status: .preview(version: "1.14.0")
        )
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        .preview(version: "1.14.0")
    }

    func wakeUp() async throws -> String {
        ""
    }

    func gotoSleep() async throws -> String {
        ""
    }

    func gotoNeutral(duration _: TimeInterval) async throws -> String {
        lock.withLock { neutral += 1 }
        return "neutral-uuid"
    }

    func runningMoveUUIDs() async throws -> Set<String> {
        []
    }

    func makeTeleop() throws -> any TeleopChannel {
        channel
    }

    func teleopPose() async throws -> TeleopTarget? {
        if let read {
            return await read()
        }
        return pose
    }
}

import Foundation
import ReachyKit

/// Owns the live teleop target for a screen: the joystick's head pose, the sliders,
/// and the body yaw it integrates while the knob sits in a rotation zone.
///
/// The integration lives here rather than in the channel because
/// `ControllerScreen`'s body-yaw slider is bound to this same target — an angle
/// drifting inside the actor would leave the slider disagreeing with the robot.
@MainActor
@Observable
public final class TeleopDriver {
    /// The world-frame goal, exactly as it goes on the wire. Every write reaches the
    /// robot as a goal, so a slider jump is as smooth as a joystick release.
    ///
    /// **`yaw` is not the joystick's angle.** The daemon measures `target_head_pose`
    /// from the base rather than from the torso — the Stewart platform is handed
    /// `head_yaw − body_yaw` — so a head meant to keep looking where the body points
    /// has to carry the body's yaw, and one that does not holds its absolute direction
    /// and visually counter-rotates: the camera stops panning at the exact moment the
    /// robot starts turning, which is what this used to do. `yaw` and `bodyYaw` are
    /// therefore one quantity in two fields, and this type is their only writer —
    /// `private(set)` is what makes that true rather than merely intended, since
    /// `@Bindable` would otherwise hand `$driver.target.bodyYaw` to any new slider.
    ///
    /// The composition is exact rather than approximate: `rpy` composes as
    /// `Rz(yaw)·Ry(pitch)·Rx(roll)`, so `Rz(body + head)·Ry·Rx` is the body-frame
    /// orientation pre-multiplied by `Rz(body)`. It stays exact only while `x` and `y`
    /// are zero — they are world-frame too, and driving them would need `Rz(bodyYaw)`
    /// applied to the pair. `z` is on the yaw axis and so is invariant.
    /// After `adopt(_:)` the channel holds the robot's `x` and `y` while this keeps
    /// them at zero, until the first push walks the two back.
    public private(set) var target: TeleopTarget {
        didSet {
            if !isAdopting {
                push()
            }
        }
    }

    public let mapping: JoystickMapping
    public private(set) var bodyYawRate: Double = 0

    /// The head's yaw in the body's frame — what the joystick asked for.
    /// `target.yaw` is this plus `target.bodyYaw`, always.
    private var relativeHeadYaw: Double

    /// Whether the robot has been left facing somewhere other than forward.
    ///
    /// Body yaw is the only axis a joystick gesture leaves behind: releasing the
    /// knob sends `apply(.zero)`, which puts pitch back at neutral and brings the
    /// head back into line with the body, while a turn integrated in a rotation
    /// zone persists until something clears it. So this is what "not in its default
    /// position" means on a screen that offers nothing but the pad.
    ///
    /// A threshold rather than `!= 0`, because `ControllerScreen` binds a slider to
    /// this same property and a gesture can leave float dust behind. `reset()`
    /// assigns a fresh target, so the reset path is exact either way.
    public var isBodyTurned: Bool {
        abs(target.bodyYaw) > Self.turnedThreshold
    }

    /// The URDF's `yaw_body` limit, which is what the daemon clamps `body_yaw` to.
    ///
    /// Mirrored here **not** as a safety limit — those stay in the daemon (project
    /// rule 2) — but because the head's world yaw is computed from this number: a body
    /// yaw the daemon silently truncates would leave the head cocked by exactly the
    /// truncation, which is the bug this file exists to fix. It was ±180°, and on a
    /// real robot that was clipped to about ±105° anyway: the daemon also clamps body
    /// yaw so `|head_yaw − body_yaw| ≤ 65°`, and this app used to send a head held at
    /// −40° forever. Composing the head makes that difference `|relativeHeadYaw|`,
    /// which never exceeds `mapping.headAngle`, so the relative clamp stays inert and
    /// the whole ±160° is reachable.
    public static let bodyYawLimit = 160.0 * .pi / 180

    /// The height and antenna sliders' ranges, which a game controller's held buttons
    /// integrate inside (`steer`). Comfortable ranges rather than safety limits — the
    /// daemon clamps anyway (project rule 2) — but an integral it truncated would wind
    /// up: hold "up" for ten seconds and the opposite button would then spend ten
    /// seconds bringing the head back from somewhere it never went.
    public nonisolated static let heightLimit = 0.03
    public nonisolated static let antennaLimit = 150.0 * .pi / 180

    /// Whether a push reached an open channel since `start`, which decides whether
    /// leaving parks the robot (`RobotSession.endTeleop`). `adopt(_:)` moves nothing.
    public private(set) var hasDriven = false

    private static let turnedThreshold = 0.5 * .pi / 180
    private static let tick = Duration.milliseconds(20)
    private var client: (any TeleopChannel)?
    private var rotationTask: Task<Void, Never>?
    /// Counts the writes of `target`, so a pose read before a gesture is not adopted
    /// after it (`adopt(from:)`).
    private var revision = 0
    private var isAdopting = false
    /// The session driven and the visit held there, from `start(_:session:)` to `stop()`.
    private var visit: (session: RobotSession, visit: TeleopVisit)?

    public init(
        target: TeleopTarget = TeleopTarget(),
        mapping: JoystickMapping = JoystickMapping()
    ) {
        self.target = target
        // A world-frame pose like any other, so what the head is doing relative to the
        // body is the difference. Seeding zero would make the first slider nudge snap
        // the head by the body's whole angle.
        relativeHeadYaw = target.yaw - target.bodyYaw
        self.mapping = mapping
    }

    /// Takes a factory rather than an address: over the relay there is no address
    /// to dial, and the channel that carries the targets is the peer connection the
    /// session is already on. Smoothing, the rotation ticker and the slider bindings
    /// are the same either way — they are about the gesture, not the transport.
    ///
    /// The channel starts from this driver's own target, not from neutral, so a driver
    /// back on screen does not walk the head out of neutral to where it already is.
    public func start(_ makeChannel: () throws -> any TeleopChannel) throws {
        guard client == nil else { return }
        let client = try makeChannel()
        self.client = client
        hasDriven = false
        let limiter = limiter
        let seed = target
        Task {
            await client.adopt(seed)
            await client.connect()
            await client.setLimiter(limiter)
        }
    }

    /// `start(_:)` for a surface that sees the robot's session, which is every surface
    /// outside a preview: it also starts from the robot's own pose, and claims a teleop
    /// visit, so the robot is parked once the last surface lets go.
    ///
    /// A gesture that lands before the pose arrives wins, because the robot has
    /// already followed it; then nothing is adopted (`adopt(from:)`).
    public func start(_ makeChannel: () throws -> any TeleopChannel, session: RobotSession) throws {
        guard client == nil else { return }
        try start(makeChannel)
        visit = (session, session.beginTeleop())
        Task { await adopt(from: session.currentPose) }
    }

    /// Starts from `pose`, the robot's own, with nothing sent: the target becomes the
    /// pose and the channel takes it as both its goal and the pose it last sent, so the
    /// first deflection moves the head from there rather than from neutral.
    ///
    /// The head's own angle is the difference of the two world-frame yaws, as `init`
    /// seeds it. `x` and `y` stay at zero here, because this type never drives them,
    /// and the channel takes the measured pair, so the first push walks them back.
    public func adopt(_ pose: TeleopTarget) {
        stopRotation()
        var held = pose
        held.x = 0
        held.y = 0
        isAdopting = true
        target = held
        isAdopting = false
        relativeHeadYaw = held.yaw - held.bodyYaw
        let client = client
        Task { await client?.adopt(pose) }
    }

    /// Reads a pose and adopts it, unless the target was written while the read was in
    /// flight — the robot has followed that write, so the pose read before it is stale.
    /// Answers whether it adopted.
    @discardableResult
    public func adopt(from read: @MainActor () async -> TeleopTarget?) async -> Bool {
        let before = revision
        guard let pose = await read(), revision == before, client != nil else { return false }
        adopt(pose)
        return true
    }

    /// Starts again from where the robot is, after something other than this driver
    /// moved it: a move, a wake, an app, a parking. The surfaces call it when they may
    /// drive again.
    ///
    /// Back to neutral when the pose cannot be read, as the surfaces did on a wake
    /// before. That reset is not this visit's driving.
    public func readopt() async {
        guard let session = visit?.session else { return }
        let before = revision
        let pose = await session.currentPose()
        guard revision == before, client != nil else { return }
        if let pose {
            adopt(pose)
        } else {
            let drove = hasDriven
            reset()
            hasDriven = drove
        }
    }

    /// How fast the emitted pose chases `target`. The default is tuned for a thumb;
    /// a followed head swaps in `.headTracking` and gives it back when it lets go
    /// (`HeadphoneTeleop`). Kept here as well as on the channel, so a channel opened
    /// while a head is followed starts with the right one.
    public private(set) var limiter = TargetSlewLimiter()

    public func useLimiter(_ limiter: TargetSlewLimiter) {
        guard limiter != self.limiter else { return }
        self.limiter = limiter
        let client = client
        Task { await client?.setLimiter(limiter) }
    }

    /// Closes the channel, and hands back a visit `start(_:session:)` claimed, which
    /// parks the robot once no other surface drives it and this visit moved the head.
    public func stop() {
        stopRotation()
        let client = client
        self.client = nil
        Task { await client?.disconnect() }
        guard let visit else { return }
        self.visit = nil
        let drove = hasDriven
        Task { await visit.session.endTeleop(visit.visit, drove: drove) }
    }

    /// Head follows the deflection; past the rotation zone the body starts turning.
    ///
    /// Written as one assignment on purpose: `didSet` fires per write, and a gesture
    /// arrives at screen rate, so two writes would double the pushes for nothing.
    public func apply(_ deflection: JoystickDeflection) {
        relativeHeadYaw = mapping.headYaw(deflection)
        var next = target
        next.pitch = mapping.headPitch(deflection)
        next.yaw = Self.worldYaw(body: next.bodyYaw, head: relativeHeadYaw)
        target = next
        setRotation(rate: mapping.bodyYawRate(deflection))
    }

    public func reset() {
        stopRotation()
        relativeHeadYaw = 0
        target = .init()
    }

    /// One tick of a game controller, written as one target for the reason `apply` is
    /// one assignment — a controller is polled at screen rate too (`GamepadTeleop`).
    ///
    /// The look goes through the pad's own mapping, rotation zone and ticker included,
    /// so a stick is a second thumb on the same pad rather than a second idea of it.
    /// What a held button adds stays inside the matching slider's range, and only an
    /// axis that moved is clamped: a target some other writer put outside that range
    /// is left where it is rather than snapped in by an unrelated tick.
    public func steer(_ step: TeleopStep) {
        if step.reset {
            reset()
            return
        }
        var next = target
        if let look = step.look {
            relativeHeadYaw = mapping.headYaw(look)
            next.pitch = mapping.headPitch(look)
        }
        if step.bodyYaw != 0 {
            next.bodyYaw = (next.bodyYaw + step.bodyYaw).clamped(to: -Self.bodyYawLimit ... Self.bodyYawLimit)
        }
        next.yaw = Self.worldYaw(body: next.bodyYaw, head: relativeHeadYaw)
        if step.roll != 0 {
            next.roll = (next.roll + step.roll).clamped(to: -mapping.headAngle ... mapping.headAngle)
        }
        if step.height != 0 {
            next.z = (next.z + step.height).clamped(to: -Self.heightLimit ... Self.heightLimit)
        }
        if let left = step.antennaLeft {
            next.antennaLeft = left
        }
        if let right = step.antennaRight {
            next.antennaRight = right
        }
        // Held against a limit a tick changes nothing, and an unchanged target is not
        // worth a push — the same guard `setBodyYaw` keeps.
        if next != target {
            target = next
        }
        if let look = step.look {
            setRotation(rate: mapping.bodyYawRate(look))
        }
    }

    /// The listener's own head, from headphones that track it (`HeadphoneTeleop`).
    ///
    /// A pose rather than a deflection, so it skips the pad's mapping and its rotation
    /// zone: following a head never turns the body, and the body keeps whatever turn
    /// it already has, with the head composed onto it as `apply` composes a thumb.
    /// Each axis stays inside `mapping.headAngle`, the pad's own reach. One assignment
    /// for the reason `apply` is one — the headphones report at their own rate.
    public func aim(_ aim: HeadAim) {
        let reach = -mapping.headAngle ... mapping.headAngle
        relativeHeadYaw = aim.yaw.clamped(to: reach)
        var next = target
        next.pitch = aim.pitch.clamped(to: reach)
        next.roll = aim.roll.clamped(to: reach)
        next.yaw = Self.worldYaw(body: next.bodyYaw, head: relativeHeadYaw)
        if next != target {
            target = next
        }
    }

    /// One integration step. Called by the ticker, and by tests without one.
    public func integrateRotation(seconds: Double) {
        guard bodyYawRate != 0 else { return }
        setBodyYaw(target.bodyYaw + bodyYawRate * seconds)
    }

    /// What `ControllerScreen`'s slider binds to, rather than a binding into `target`:
    /// a slider that moved the body without the head would be the same bug in a second
    /// place, and the ticker and the slider have to clamp alike.
    public var bodyYaw: Double {
        get { target.bodyYaw }
        set { setBodyYaw(newValue) }
    }

    /// The other axes a screen may drive. `yaw` and `pitch` are absent on purpose: the
    /// pad owns them, and `yaw` is composed rather than set.
    public var roll: Double {
        get { target.roll }
        set { target.roll = newValue }
    }

    public var z: Double {
        get { target.z }
        set { target.z = newValue }
    }

    public var antennaLeft: Double {
        get { target.antennaLeft }
        set { target.antennaLeft = newValue }
    }

    public var antennaRight: Double {
        get { target.antennaRight }
        set { target.antennaRight = newValue }
    }

    /// The one place body yaw is written. One assignment for the same reason `apply`
    /// is one, and the equality guard is not an optimisation: held against the limit,
    /// the ticker would otherwise push an unchanged target fifty times a second.
    private func setBodyYaw(_ angle: Double) {
        var next = target
        next.bodyYaw = angle.clamped(to: -Self.bodyYawLimit ... Self.bodyYawLimit)
        next.yaw = Self.worldYaw(body: next.bodyYaw, head: relativeHeadYaw)
        guard next != target else { return }
        target = next
    }

    /// Clamped rather than wrapped: `TargetSlewLimiter` is linear in the scalar, so a
    /// wrap would walk the head the long way round at `headAngularRate`. The sum does
    /// overrun — turn the body to its limit, then ease the thumb back to the boundary,
    /// where the head asks for its full lead again — and losing a few degrees of lead
    /// at the extreme is the cheap end of that.
    private static func worldYaw(body: Double, head: Double) -> Double {
        (body + head).clamped(to: -.pi ... .pi)
    }

    private func setRotation(rate: Double) {
        bodyYawRate = rate
        guard rate != 0 else {
            stopRotation()
            return
        }
        guard rotationTask == nil else { return }
        rotationTask = Task { [weak self] in
            var last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.tick)
                let now = ContinuousClock.now
                let elapsed = last.duration(to: now)
                last = now
                guard let self else { return }
                integrateRotation(seconds: elapsed.inSeconds)
            }
        }
    }

    private func stopRotation() {
        bodyYawRate = 0
        rotationTask?.cancel()
        rotationTask = nil
    }

    private func push() {
        revision += 1
        guard let client else { return }
        hasDriven = true
        let target = target
        Task { await client.send(target) }
    }
}

private extension Duration {
    var inSeconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) * 1e-18
    }
}

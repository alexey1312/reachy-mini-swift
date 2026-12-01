import Foundation

/// The driver's three ranges, in a file of their own because `TeleopDriver.swift` is
/// at SwiftLint's file length limit.
public extension TeleopDriver {
    /// The URDF's `yaw_body` limit, which is what the daemon clamps `body_yaw` to.
    ///
    /// Mirrored here **not** as a safety limit — those stay in the daemon (project
    /// rule 2) — but because the head's world yaw is computed from this number: a body
    /// yaw the daemon silently truncates would leave the head cocked by exactly the
    /// truncation, which is the bug `TeleopDriver` exists to fix. It was ±180°, and on a
    /// real robot that was clipped to about ±105° anyway: the daemon also clamps body
    /// yaw so `|head_yaw − body_yaw| ≤ 65°`, and this app used to send a head held at
    /// −40° forever. Composing the head makes that difference `|relativeHeadYaw|`,
    /// which never exceeds `mapping.headAngle`, so the relative clamp stays inert and
    /// the whole ±160° is reachable.
    static let bodyYawLimit = 160.0 * .pi / 180

    /// The height and antenna sliders' ranges, which a game controller's held buttons
    /// integrate inside (`steer`). Comfortable ranges rather than safety limits — the
    /// daemon clamps anyway (project rule 2) — but an integral it truncated would wind
    /// up: hold "up" for ten seconds and the opposite button would then spend ten
    /// seconds bringing the head back from somewhere it never went.
    nonisolated static let heightLimit = 0.03
    nonisolated static let antennaLimit = 150.0 * .pi / 180
}

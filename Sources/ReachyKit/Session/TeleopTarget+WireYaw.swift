import Foundation

extension TeleopTarget {
    /// How far the head stays from the angle where the daemon loses the side.
    ///
    /// The daemon adds its speech sway after the target arrives, up to 11.25° of yaw,
    /// 6.75° of pitch and 3.38° of roll (1.16.0). Full sway needs 17.1°.
    static let wireYawMargin = 18.0 * .pi / 180

    /// The head yaw that goes on the wire: `yaw`, stopped before the daemon reads the
    /// head on the other side of the robot.
    ///
    /// The daemon keeps the body within 65° of the head, and it compares the two angles
    /// without a wrap (pollen-robotics/reachy_mini#1640). A head that it reads at −179°
    /// beside a body at 150° is 329° away for it, so it swings the body about 270° at
    /// full speed. One robot fell over.
    ///
    /// The limit is not ±180°. The daemon reads the yaw from the first row of the
    /// matrix, and a pitch and a roll together move that reading by
    /// `atan2(sin(pitch) · sin(roll), cos(roll))`. The whole range moves by the same
    /// angle, up to 28° at 40° of each.
    ///
    /// Both channels apply this to the frame they send, after the limiter. The limiter
    /// moves each axis at its own rate, so two safe goals can have an unsafe frame
    /// between them. A take from an older build goes out through the same two channels.
    ///
    /// This is not a motion limit of the robot (project rule 2). Those stay in the daemon.
    var wireYaw: Double {
        let shift = atan2(sin(pitch) * sin(roll), cos(roll))
        let reach = Double.pi - Self.wireYawMargin
        return yaw.clamped(to: shift - reach ... shift + reach)
    }
}

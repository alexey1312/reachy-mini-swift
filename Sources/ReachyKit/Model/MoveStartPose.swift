import Foundation

/// The pose a recorded move begins in: its first frame.
///
/// The robot has to be there before the move starts. `play_move` writes the first
/// frame as the target at once, and a head that is somewhere else snaps to it.
/// From the neutral pose alone that is up to 44° of the head and 165° of an antenna,
/// measured over the three libraries on 2026-12-28.
///
/// No daemon route answers with a frame, so the poses are a table
/// (`Scripts/move-start-poses.py`). A recording that changed since is met by its old
/// first frame, and one the table does not know by the neutral pose. Both leave a
/// smaller jump than no lead-in at all.
struct MoveStartPose: Equatable, Sendable {
    /// Metres.
    var x = 0.0
    var y = 0.0
    var z = 0.0
    /// Radians, as are the rest.
    var roll = 0.0
    var pitch = 0.0
    var yaw = 0.0
    /// Right, then left.
    var antennas = RobotConnection.zeroAntennas
    var bodyYaw = 0.0

    static let neutral = MoveStartPose()

    /// The first frame of a move, or the neutral pose for a move the table does not hold.
    static func of(dataset: String, move: String) -> MoveStartPose {
        guard let rows = table[dataset] else { return .neutral }
        for row in rows.split(separator: "\n") {
            let fields = row.split(separator: " ")
            guard fields.first.map(String.init) == move else { continue }
            let values = fields.dropFirst().compactMap { Double($0) }
            guard values.count == 9 else { return .neutral }
            return MoveStartPose(
                x: values[0] / 10000, y: values[1] / 10000, z: values[2] / 10000,
                roll: values[3] / 1000, pitch: values[4] / 1000, yaw: values[5] / 1000,
                antennas: [values[6] / 1000, values[7] / 1000],
                bodyYaw: values[8] / 1000
            )
        }
        return .neutral
    }
}

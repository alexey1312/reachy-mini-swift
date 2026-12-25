import Foundation

/// What the face says. Each case is a claim about the robot, and the caller owns it:
/// this module only knows how a claim looks.
public enum ReachyFacePose: CaseIterable, Hashable, Sendable {
    /// Claims nothing: the state is unknown, or it belongs to something else.
    case neutral
    case asleep
    case waking
    case settling
    case ready
    case listening
    case thinking
    case speaking
    case moving
    case searching
    case happy
    case lost
}

/// Where each part of the face is, in points of the icon's 1024-point canvas and in degrees.
///
/// The lenses do not blink and there is no mouth, because the robot has neither.
/// So there is nothing here but a head and two antennas.
struct ReachyFaceFrame: Equatable {
    /// The head's tilt. Positive is clockwise as the reader sees it.
    var tilt = 0.0
    var x = 0.0
    /// Positive is down.
    var y = 0.0
    /// How far each antenna leans outward from its angle in the icon.
    var leftAntenna = 0.0
    var rightAntenna = 0.0
    /// Where the head is turned to: the goggles move across the shell.
    var gazeX = 0.0
    var gazeY = 0.0

    private var parts: [Double] {
        [tilt, x, y, leftAntenna, rightAntenna, gazeX, gazeY]
    }

    func distance(to other: Self) -> Double {
        zip(parts, other.parts).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
    }

    func mixed(with other: Self, by amount: Double) -> Self {
        func mix(_ path: KeyPath<Self, Double>) -> Double {
            self[keyPath: path] + (other[keyPath: path] - self[keyPath: path]) * amount
        }
        return Self(
            tilt: mix(\.tilt), x: mix(\.x), y: mix(\.y),
            leftAntenna: mix(\.leftAntenna), rightAntenna: mix(\.rightAntenna),
            gazeX: mix(\.gazeX), gazeY: mix(\.gazeY)
        )
    }
}

extension ReachyFacePose {
    /// How long the one jump of `happy` lasts.
    static let jump: TimeInterval = 1.2

    /// Whether the pose moves for as long as it holds.
    var repeats: Bool {
        switch self {
        case .waking, .thinking, .moving, .searching: true
        case .neutral, .asleep, .settling, .ready, .listening, .speaking, .happy, .lost: false
        }
    }

    /// Whether a sound level moves the pose.
    var followsSound: Bool {
        self == .listening || self == .speaking
    }

    /// The pose with no motion: what Reduce Motion and a capture draw, and where every
    /// motion starts. It carries the meaning alone, so no two may look the same.
    var still: ReachyFaceFrame {
        switch self {
        case .neutral: ReachyFaceFrame(leftAntenna: 22, rightAntenna: 22)
        case .asleep: ReachyFaceFrame(tilt: 5, y: 62, leftAntenna: 104, rightAntenna: 104)
        case .waking: ReachyFaceFrame(y: 62, leftAntenna: 40, rightAntenna: 40)
        case .settling: ReachyFaceFrame(tilt: 3, y: 36, leftAntenna: 48, rightAntenna: 48)
        case .ready: ReachyFaceFrame(y: -10, leftAntenna: -6, rightAntenna: -6)
        case .listening: ReachyFaceFrame(tilt: 9, y: -6, leftAntenna: -16, rightAntenna: -12, gazeX: 6)
        case .thinking: ReachyFaceFrame(tilt: -7, leftAntenna: -10, rightAntenna: 42, gazeX: 14, gazeY: -18)
        case .speaking: ReachyFaceFrame(leftAntenna: 30, rightAntenna: 30, gazeY: 4)
        case .moving: ReachyFaceFrame(tilt: 9, y: -14, leftAntenna: 24, rightAntenna: -18)
        case .searching: ReachyFaceFrame(tilt: 3, x: 14, leftAntenna: -12, rightAntenna: -12, gazeX: 30)
        case .happy: ReachyFaceFrame(leftAntenna: 18, rightAntenna: 18, gazeY: -10)
        case .lost: ReachyFaceFrame(leftAntenna: 100, rightAntenna: 100, gazeY: 10)
        }
    }

    /// The pose `time` seconds after it began, at a sound level from 0 to 1.
    ///
    /// `level` does nothing to a pose that does not follow sound.
    func frame(at time: TimeInterval, level: Double) -> ReachyFaceFrame {
        var frame = still
        func wave(_ period: TimeInterval) -> Double {
            cos(2 * .pi * time / period)
        }
        switch self {
        case .waking:
            // Down is where the still frame has them, so the cycle lifts first.
            let lift = (1 - wave(2.4)) / 2
            frame.leftAntenna -= 46 * lift
            frame.rightAntenna -= 46 * lift
        case .thinking:
            let swap = (1 - wave(3.6)) / 2
            frame.leftAntenna += 52 * swap
            frame.rightAntenna -= 52 * swap
        case .moving:
            let sway = wave(1.6)
            frame.tilt *= sway
            frame.y += 14 * (1 - sway * sway)
            frame.leftAntenna = 3 + 21 * sway
            frame.rightAntenna = 3 - 21 * sway
        case .searching:
            let side = wave(4.4)
            frame.tilt *= side
            frame.x *= side
            frame.gazeX *= side
        case .happy where time < Self.jump:
            frame.y += Self.jumpOffset(time / Self.jump)
        case .listening:
            frame.tilt += 4 * level
            frame.leftAntenna -= 8 * level
            frame.rightAntenna -= 8 * level
        case .speaking:
            frame.y -= 26 * level
            frame.leftAntenna += 18 * level
            frame.rightAntenna += 18 * level
        case .neutral, .asleep, .settling, .ready, .happy, .lost:
            break
        }
        return frame
    }

    /// A crouch, the jump, and a small second bounce, over a progress from 0 to 1.
    private static func jumpOffset(_ progress: Double) -> Double {
        switch progress {
        case ..<0.25: 26 * sin(.pi * progress / 0.25)
        case ..<0.75: -52 * sin(.pi * (progress - 0.25) / 0.5)
        default: 8 * sin(.pi * (progress - 0.75) / 0.25)
        }
    }
}

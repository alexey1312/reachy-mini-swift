import Foundation

/// The face over time: which pose it is in, since when, and what it came from.
///
/// **A value with the date handed in, and not a SwiftUI animation.** Three motions meet
/// here: the change from pose to pose, the pose's own cycle and the sound. SwiftUI does not
/// say what an animation does when the value under it also changes on every frame. Computed
/// in one place, a change of pose starts from the frame on screen, and a test can hold that.
struct ReachyFaceMotion {
    /// How long a change of pose takes.
    static let settle: TimeInterval = 0.45
    /// How long a new sound level takes to arrive. The app reports about fifteen a second,
    /// so this spans the gap between two.
    static let ramp: TimeInterval = 0.12

    private(set) var pose: ReachyFacePose
    private var began: Date
    /// The frame on screen when the pose changed. Nil for the first pose.
    private var origin: ReachyFaceFrame?
    private var level = Level()

    private struct Level {
        var from = 0.0
        var to = 0.0
        var since = Date.distantPast

        func value(at date: Date) -> Double {
            from + (to - from) * min(max(date.timeIntervalSince(since) / ramp, 0), 1)
        }
    }

    init(pose: ReachyFacePose, at date: Date) {
        self.pose = pose
        began = date
    }

    mutating func change(to pose: ReachyFacePose, at date: Date) {
        guard pose != self.pose else { return }
        origin = frame(at: date)
        self.pose = pose
        began = date
        // The next speaker's level is another person's sound.
        level = Level()
    }

    mutating func hear(_ value: Double, at date: Date) {
        level = Level(from: level.value(at: date), to: min(max(value, 0), 1), since: date)
    }

    func frame(at date: Date) -> ReachyFaceFrame {
        let time = max(date.timeIntervalSince(began), 0)
        let target = pose.frame(at: time, level: level.value(at: date))
        guard let origin, time < Self.settle else { return target }
        let progress = time / Self.settle
        return origin.mixed(with: target, by: progress * progress * (3 - 2 * progress))
    }

    /// Whether a later frame can differ from this one. What lets the view stop drawing:
    /// a face at rest must not cost thirty redraws a second.
    func isMoving(at date: Date) -> Bool {
        let time = date.timeIntervalSince(began)
        if pose.repeats || (origin != nil && time < Self.settle) {
            return true
        }
        if pose == .happy, time < ReachyFacePose.jump {
            return true
        }
        return pose.followsSound && (level.to > 0 || date.timeIntervalSince(level.since) < Self.ramp)
    }
}

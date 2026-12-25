import Foundation
@testable import ReachyDesign
import Testing

/// The face says what the robot does. So each claim here is one a reader would notice:
/// two states that look the same, a motion with nothing behind it, or a jump.
@Suite("Reachy face")
struct ReachyFaceTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func moment(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    @Test("every pose has a still frame of its own")
    func stillFramesDiffer() {
        let poses = ReachyFacePose.allCases
        for (index, pose) in poses.enumerated() {
            for other in poses.dropFirst(index + 1) {
                #expect(pose.still.distance(to: other.still) > 5, "\(pose) looks like \(other)")
            }
        }
    }

    @Test(
        "a repeated pose starts on its still frame and leaves it",
        arguments: ReachyFacePose.allCases.filter(\.repeats)
    )
    func repeatedPosesMove(_ pose: ReachyFacePose) {
        let motion = ReachyFaceMotion(pose: pose, at: start)
        let travel = stride(from: 0.0, through: 6, by: 0.05)
            .map { motion.frame(at: moment($0)).distance(to: pose.still) }.max() ?? 0

        #expect(motion.frame(at: start).distance(to: pose.still) < 0.001)
        #expect(travel > 5)
        #expect(motion.isMoving(at: moment(60)))
    }

    @Test(
        "the other poses stand still when they have settled",
        arguments: ReachyFacePose.allCases.filter { !$0.repeats }
    )
    func otherPosesStandStill(_ pose: ReachyFacePose) {
        let motion = ReachyFaceMotion(pose: pose, at: start)

        #expect(motion.frame(at: moment(2)) == pose.still)
        #expect(motion.frame(at: moment(30)) == pose.still)
        #expect(motion.isMoving(at: moment(2)) == false)
    }

    @Test("a happy Reachy jumps one time")
    func happyJumpsOnce() {
        let motion = ReachyFaceMotion(pose: .happy, at: start)
        let top = stride(from: 0.0, through: 1.2, by: 0.02).map { motion.frame(at: moment($0)).y }.min() ?? 0

        #expect(top < ReachyFacePose.happy.still.y - 30)
        #expect(motion.isMoving(at: moment(1)))
        #expect(motion.isMoving(at: moment(1.3)) == false)
        #expect(motion.frame(at: moment(1.3)) == ReachyFacePose.happy.still)
    }

    @Test("sound moves a listening and a speaking face", arguments: [ReachyFacePose.listening, .speaking])
    func soundMoves(_ pose: ReachyFacePose) {
        var motion = ReachyFaceMotion(pose: pose, at: start)
        motion.hear(0.8, at: moment(2))

        #expect(motion.isMoving(at: moment(2.05)))
        #expect(motion.frame(at: moment(2.2)).distance(to: pose.still) > 5)

        motion.hear(0, at: moment(3))
        #expect(motion.frame(at: moment(4)) == pose.still)
        #expect(motion.isMoving(at: moment(4)) == false)
    }

    /// A muted app sends no zero. It sends nothing.
    @Test("a sound that stops coming is silence", arguments: [ReachyFacePose.listening, .speaking])
    func soundEnds(_ pose: ReachyFacePose) {
        var motion = ReachyFaceMotion(pose: pose, at: start)
        motion.hear(0.8, at: moment(2))

        #expect(motion.frame(at: moment(2.3)).distance(to: pose.still) > 5)
        #expect(motion.frame(at: moment(3)) == pose.still)
        #expect(motion.isMoving(at: moment(3)) == false)

        motion.hear(0.8, at: moment(4))
        #expect(motion.isMoving(at: moment(4)))
        #expect(motion.frame(at: moment(4)) == pose.still)
    }

    @Test("the noise of a quiet room is silence")
    func roomNoise() {
        var motion = ReachyFaceMotion(pose: .listening, at: start)
        for time in stride(from: 2.0, to: 4, by: 1.0 / 15) {
            motion.hear(ReachyFaceMotion.floor / 2, at: moment(time))
            #expect(motion.isMoving(at: moment(time)) == false)
        }
        #expect(motion.frame(at: moment(4)) == ReachyFacePose.listening.still)
    }

    @Test("the level of one speaker does not reach the pose of the next")
    func changeForgetsTheSound() {
        var motion = ReachyFaceMotion(pose: .speaking, at: start)
        motion.hear(1, at: moment(2))
        motion.change(to: .listening, at: moment(2.2))

        #expect(motion.isMoving(at: moment(2.68)) == false)
    }

    @Test("sound moves no other face", arguments: ReachyFacePose.allCases.filter { !$0.followsSound && !$0.repeats })
    func soundMovesNothingElse(_ pose: ReachyFacePose) {
        var motion = ReachyFaceMotion(pose: pose, at: start)
        motion.hear(1, at: moment(2))

        #expect(motion.frame(at: moment(3)) == pose.still)
        #expect(motion.isMoving(at: moment(3)) == false)
    }

    @Test("a level arrives as a ramp, not as a step")
    func levelRamps() {
        var motion = ReachyFaceMotion(pose: .speaking, at: start)
        motion.hear(1, at: moment(2))
        let before = motion.frame(at: moment(2))

        #expect(before == ReachyFacePose.speaking.still)
        #expect(motion.frame(at: moment(2.01)).distance(to: before) < 10)
    }

    @Test("a new pose starts from the frame on screen", arguments: ReachyFacePose.allCases)
    func changeDoesNotJump(_ pose: ReachyFacePose) {
        // In the middle of a sway, and again in the middle of the blend out of it.
        var motion = ReachyFaceMotion(pose: .moving, at: start)
        for time in [1.3, 1.45] {
            let before = motion.frame(at: moment(time))
            motion.change(to: pose, at: moment(time))
            #expect(motion.frame(at: moment(time)).distance(to: before) < 0.001)
            #expect(motion.frame(at: moment(time + 0.01)).distance(to: before) < 15)
        }
    }

    /// The disc clips what crosses its edge, and an antenna tip cut flat was the fault
    /// that the stickers had.
    @Test("no part of the face leaves the disc", arguments: ReachyFacePose.allCases)
    func staysInsideTheDisc(_ pose: ReachyFacePose) {
        var motion = ReachyFaceMotion(pose: pose, at: start)
        motion.hear(1, at: start)
        for time in stride(from: 0.0, through: 8, by: 0.05) {
            let reach = ReachyFaceGeometry.reach(of: motion.frame(at: moment(time)))
            #expect(reach <= ReachyFaceGeometry.discRadius, "at \(time) s")
        }
    }
}

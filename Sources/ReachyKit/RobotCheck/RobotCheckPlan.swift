import Foundation

/// The robot check as one value and one `handle(_:)`: which step is on screen, what each
/// step found, and the one motion that may be on its way.
///
/// Pure, because the check moves the robot while other things can take it: a cancel, an
/// app, another phone, or a lost link. `RobotCheckWalkTests` walks the real function
/// through each order of events and holds these rules:
///
/// - One motion at a time. An effect that moves the robot goes out only while
///   ``motion`` is `nil`.
/// - No wake and no probe after a cancel. Only the way back is left then.
/// - The check ends with the robot as it was, or ``restoration`` says that it is not.
/// - An answer that belongs to an earlier step changes nothing (``ticket``).
public struct RobotCheckPlan: Hashable, Sendable {
    public enum Part: String, CaseIterable, Hashable, Sendable {
        case motors, camera, microphone, sound
    }

    public enum Screen: Hashable, Sendable {
        case intro
        case part(Part)
        /// The robot goes back to its start before the report shows or the screen closes.
        case restoring
        case report
        case closed
    }

    public enum Verdict: String, Hashable, Sendable, CaseIterable {
        case pass
        case problem
        case notChecked = "not-checked"
    }

    /// Why a step has its verdict. The raw value is the name in the report, so a report
    /// reads the same in each language. The screen picks the words.
    public enum Reason: String, Hashable, Sendable, CaseIterable {
        // Passed.
        case ownerConfirmed = "owner-confirmed"
        case movedAsCommanded = "moved-as-commanded"
        case robotHeardVoice = "robot-heard-voice"
        // Problems.
        case robotReportsFault = "robot-reports-fault"
        case missedPosition = "missed-position"
        case ownerSawNoMovement = "owner-saw-no-movement"
        case ownerSawNoPicture = "owner-saw-no-picture"
        case robotHeardNothing = "robot-heard-nothing"
        case ownerHeardNothing = "owner-heard-nothing"
        // Not checked.
        case skipped
        case appRunning = "app-running"
        case robotBusy = "robot-busy"
        case robotOff = "robot-off"
        case asleep
        case noMeasurement = "no-measurement"
        case connectionLost = "connection-lost"
        case refused
        case noCamera = "no-camera"
        case noMicrophoneReading = "no-microphone-reading"
        case noSpeaker = "no-speaker"
        case mediaInUse = "media-in-use"
    }

    public struct Result: Hashable, Sendable {
        public let verdict: Verdict
        public let reason: Reason

        public init(_ verdict: Verdict, _ reason: Reason) {
            self.verdict = verdict
            self.reason = reason
        }
    }

    public enum Motion: Hashable, Sendable {
        case wake
        /// The walk to one of `MotorProbe.targets`, and the reading after it.
        case probe(Int)
        case returnToStart
        case sleep
    }

    /// How a motion ended. `reading` is `nil` when the robot did not report each motor.
    public enum Outcome: Hashable, Sendable {
        case done(reading: MotorProbe.Reading?)
        /// The robot can have moved: the command went out, and the end is not known.
        case failed(Reason)
        /// The command never went out, so the robot is where it was.
        case refused(Reason)
    }

    /// What became of the robot's first state.
    public enum Restoration: Hashable, Sendable {
        /// The check did not move the robot.
        case notNeeded
        case restored
        case notRestored(Reason)
    }

    public enum Event: Hashable, Sendable {
        case begin
        /// The owner starts the movement. `isAwake` is the robot's state at that moment.
        case runMotors(isAwake: Bool)
        case motionEnded(ticket: Int, Outcome)
        /// The owner's answer to "did it move?".
        case sawMovement(Bool)
        case faultsReported(MotorFaults)
        /// A finding that can arrive late: the robot heard a voice, or cannot be asked.
        case found(ticket: Int, Result)
        /// The owner's answer on a step, and the step after it.
        case answer(Result)
        /// The next step. A step with no finding is then skipped.
        case next
        /// The next step, because this one cannot run: the reason replaces "skipped".
        case passOver(Reason)
        case cancel
    }

    public enum Effect: Hashable, Sendable {
        case move(Motion, ticket: Int)
    }

    public private(set) var screen: Screen = .intro
    public private(set) var motion: Motion?
    /// Changes with each step and with each motion, so a late answer names an old one.
    public private(set) var ticket = 0
    public private(set) var restoration: Restoration = .notNeeded
    public private(set) var faults: MotorFaults?
    /// One entry for each probe that ended.
    public private(set) var readings: [MotorProbe.Reading?] = []
    /// Why the movement stopped early.
    public private(set) var probeFailure: Reason?
    public private(set) var sawMovement: Bool?
    public private(set) var isCancelled = false

    private var findings: [Part: Result] = [:]
    private var passedOver: [Part: Reason] = [:]
    /// The probe moved the robot away from the pose that it started in.
    private var owesPose = false
    /// The check woke a robot that slept.
    private var owesSleep = false
    /// The owner left the step while a motion was on its way.
    private var leavesStep = false
    private var ranMotors = false

    public init() {}

    /// The movement is over, and the owner has not said what they saw.
    public var asksAboutMovement: Bool {
        screen == .part(.motors) && ranMotors && motion == nil && probeFailure == nil && sawMovement == nil
    }

    /// The motor step can start its movement.
    public var canRunMotors: Bool {
        screen == .part(.motors) && !ranMotors && motion == nil
    }

    public mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case .begin: screen == .intro ? show(.part(.motors)) : []
        case let .runMotors(isAwake): runMotors(isAwake: isAwake)
        case let .motionEnded(ticket, outcome): end(ticket: ticket, outcome)
        case .next: next(because: nil)
        case let .passOver(reason): next(because: reason)
        case .cancel: cancel()
        case let .answer(result): answer(result)
        case .sawMovement, .faultsReported, .found: note(event)
        }
    }

    /// The events that add a fact and move nothing.
    private mutating func note(_ event: Event) -> [Effect] {
        switch event {
        case let .sawMovement(answer) where asksAboutMovement:
            sawMovement = answer
        case let .faultsReported(new) where screen != .closed && !new.isEmpty:
            faults = faults?.merging(new) ?? new
        case let .found(ticket, result) where ticket == self.ticket:
            guard case let .part(part) = screen, part != .motors else { break }
            findings[part] = result
        default:
            break
        }
        return []
    }
}

// MARK: - Results

public extension RobotCheckPlan {
    /// One entry for each motor, from the two poses.
    var evidence: [MotorProbe.Evidence] {
        MotorProbe.evidence(from: readings)
    }

    /// What a step found, or `nil` while it has found nothing.
    func finding(_ part: Part) -> Result? {
        part == .motors ? motorFinding : findings[part]
    }

    /// What a step found, and "skipped" for one that found nothing.
    func result(_ part: Part) -> Result {
        finding(part) ?? Result(.notChecked, passedOver[part] ?? .skipped)
    }

    /// The worst answer wins, and a motor that nothing measured is never a pass.
    private var motorFinding: Result? {
        if faults != nil {
            return Result(.problem, .robotReportsFault)
        }
        if sawMovement == false {
            return Result(.problem, .ownerSawNoMovement)
        }
        if let probeFailure {
            return Result(.notChecked, probeFailure)
        }
        guard readings.count == MotorProbe.targets.count else { return nil }
        let verdicts = evidence.map(\.verdict)
        if verdicts.contains(.problem) {
            return Result(.problem, .missedPosition)
        }
        return verdicts.contains(.notChecked)
            ? Result(.notChecked, .noMeasurement)
            : Result(.pass, .movedAsCommanded)
    }
}

// MARK: - Steps and motions

private extension RobotCheckPlan {
    mutating func runMotors(isAwake: Bool) -> [Effect] {
        guard canRunMotors else { return [] }
        ranMotors = true
        owesSleep = !isAwake
        return start(isAwake ? .probe(0) : .wake)
    }

    mutating func end(ticket: Int, _ outcome: Outcome) -> [Effect] {
        guard ticket == self.ticket, let ended = motion else { return [] }
        motion = nil
        switch ended {
        case .wake: return afterWake(outcome)
        case let .probe(index): return afterProbe(index, outcome)
        case .returnToStart: owesPose = false
        case .sleep: owesSleep = false
        }
        record(outcome)
        return wayBack()
    }

    mutating func answer(_ result: Result) -> [Effect] {
        guard case let .part(part) = screen, part != .motors else { return [] }
        findings[part] = result
        return leave(part)
    }

    mutating func next(because reason: Reason?) -> [Effect] {
        guard case let .part(part) = screen else { return [] }
        passedOver[part] = reason
        return leave(part)
    }

    mutating func show(_ next: Screen) -> [Effect] {
        screen = next
        ticket += 1
        leavesStep = false
        return []
    }

    mutating func start(_ next: Motion) -> [Effect] {
        motion = next
        ticket += 1
        if case .probe = next {
            owesPose = true
        }
        return [.move(next, ticket: ticket)]
    }

    /// Another motion may follow: the owner is still on the step and did not cancel.
    var goesOn: Bool {
        !isCancelled && !leavesStep
    }

    mutating func afterWake(_ outcome: Outcome) -> [Effect] {
        switch outcome {
        case .done:
            return goesOn ? start(.probe(0)) : wayBack()
        case let .failed(reason):
            probeFailure = reason
        case let .refused(reason):
            probeFailure = reason
            owesSleep = false
        }
        return wayBack()
    }

    mutating func afterProbe(_ index: Int, _ outcome: Outcome) -> [Effect] {
        switch outcome {
        case let .done(reading):
            readings.append(reading)
            if goesOn, index + 1 < MotorProbe.targets.count {
                return start(.probe(index + 1))
            }
        case let .failed(reason):
            probeFailure = reason
        case let .refused(reason):
            probeFailure = reason
            if index == 0 {
                owesPose = false
                return wayBack()
            }
        }
        return start(.returnToStart)
    }

    /// A failure stays: a sleep that worked does not hide a pose that did not.
    mutating func record(_ outcome: Outcome) {
        switch outcome {
        case let .failed(reason), let .refused(reason): restoration = .notRestored(reason)
        case .done where restoration == .notNeeded: restoration = .restored
        case .done: break
        }
    }

    /// Runs after each motion: the rest of the way back, or the step that waits for it.
    mutating func wayBack() -> [Effect] {
        guard isCancelled || screen == .restoring else {
            guard leavesStep else { return [] }
            return show(.part(.camera))
        }
        return finish()
    }

    mutating func leave(_ part: Part) -> [Effect] {
        guard motion == nil else {
            leavesStep = true
            return []
        }
        let parts = Part.allCases
        guard let index = parts.firstIndex(of: part), index + 1 < parts.count else { return finish() }
        return show(.part(parts[index + 1]))
    }

    mutating func cancel() -> [Effect] {
        switch screen {
        case .closed:
            return []
        case .report:
            return show(.closed)
        case .intro, .part, .restoring:
            guard !isCancelled else { return [] }
            isCancelled = true
            guard motion == nil else {
                // The motion on its way is at most a second from its end. The way back
                // starts there, because a second command beside it would fight it.
                screen = .restoring
                return []
            }
            return finish()
        }
    }

    /// The pose first, and then the sleep. A cancelled check closes, unless the robot is
    /// not as it was: then the report is what says so.
    mutating func finish() -> [Effect] {
        if owesPose {
            screen = .restoring
            return start(.returnToStart)
        }
        if owesSleep {
            screen = .restoring
            return start(.sleep)
        }
        if isCancelled {
            if case .notRestored = restoration {
                return show(.report)
            }
            return show(.closed)
        }
        return show(.report)
    }
}

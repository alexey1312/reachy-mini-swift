import Foundation
import Observation
import ReachyKit
import ReachyMedia
import ReachyScene

/// The robot check on screen: `RobotCheckPlan` decides, and this runs what it decides.
///
/// **A motion is a task of this model and not of a view.** A cancel, a sheet that goes away
/// and a shell that is thrown away all leave the way back running, so the robot returns to
/// its start. `RootRobotCheck` holds the model until the plan is over.
///
/// **The check belongs to one connection.** A reader can change robots while a walk runs,
/// and the way back must not go to the second robot. So each motion compares
/// `RobotSession.robotCheckConnection` with the one the check began on.
@MainActor
@Observable
final class RobotCheckModel: Identifiable {
    typealias ReadPose = RobotSenses.ReadPose

    /// Where the camera step gets its picture, and if this model must stop it again.
    struct Camera {
        let session: CameraSession
        let isOwned: Bool
    }

    /// What the report needs and the session does not know.
    struct ReportContext {
        var app: AppVersion = .current
        var platform: String = RobotCheckModel.platform
        var accountName: String?
        var journal: ConnectionJournal?
        var now: @MainActor () -> Date = { .now }
    }

    let session: RobotSession
    private(set) var plan = RobotCheckPlan()
    private(set) var sleepPose: SleepPoseCheck = .reading
    private(set) var hearing: RobotHearing = .listening
    private(set) var hasPlayedSound = false
    /// The robot refused the sound itself. A level that the app could not read is not this.
    private var wasSoundRefused = false
    private(set) var camera: CameraSession?
    /// Made once, when the check ends. A report that changed under the reader would not be
    /// the text that they read before they shared it.
    private(set) var report: RobotCheckReport?

    let audio: AudioSettingsModel
    /// Stops the app that holds the robot, as each surface that drives the robot does.
    let ownership: TeleopOwnership

    @ObservationIgnored private let readPose: ReadPose?
    @ObservationIgnored private let makeCamera: @MainActor () -> Camera?
    @ObservationIgnored private let context: ReportContext
    @ObservationIgnored private let connection: UUID
    @ObservationIgnored private let settleTime: Duration
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private var ownsCamera = false
    /// The pose before the first probe, which is where the robot goes back to.
    @ObservationIgnored private var startPose: TeleopTarget?
    @ObservationIgnored private(set) var motion: Task<Void, Never>?

    init(
        session: RobotSession,
        readPose: ReadPose?,
        makeCamera: @escaping @MainActor () -> Camera? = { nil },
        context: ReportContext = ReportContext(),
        audio: AudioSettingsModel? = nil,
        ownership: TeleopOwnership? = nil,
        settleTime: Duration = MotorProbe.settleTime,
        pollInterval: Duration = .milliseconds(250)
    ) {
        self.session = session
        self.readPose = readPose
        self.makeCamera = makeCamera
        self.context = context
        self.audio = audio ?? AudioSettingsModel()
        self.ownership = ownership ?? TeleopOwnership()
        self.settleTime = settleTime
        self.pollInterval = pollInterval
        connection = session.robotCheckConnection
    }

    // MARK: - What the steps ask

    /// Why a step cannot run now, or `nil` when it can. The step then says so, and Continue
    /// puts the reason in the report.
    func obstacle(for part: RobotCheckPlan.Part) -> RobotCheckPlan.Reason? {
        guard session.robotCheckConnection == connection else { return .connectionLost }
        switch part {
        case .motors:
            // Its own walk holds the robot, and that is not an obstacle to itself.
            guard plan.motion == nil else { return nil }
            if let obstacle = session.robotCheckObstacle { return obstacle }
            return session.capability((any PoseMoveClient).self) == nil ? .refused : nil
        case .camera:
            return session.hasCamera && camera != nil ? nil : .noCamera
        case .microphone:
            return session.isBackendRunning ? nil : .robotOff
        case .sound:
            guard session.canPlayTestSound else { return .noSpeaker }
            return session.isBackendRunning ? nil : .robotOff
        }
    }

    var canMove: Bool {
        plan.canRunMotors && obstacle(for: .motors) == nil && (session.isAwake || sleepPose.allowsWake)
    }

    /// The step can be left open only while nothing is owed to the robot.
    var mayDismiss: Bool {
        switch plan.screen {
        case .intro, .report, .closed: true
        case .part, .restoring: false
        }
    }

    // MARK: - What the owner does

    func begin() {
        send(.begin)
    }

    func move() {
        guard canMove else { return }
        send(.runMotors(isAwake: session.isAwake))
    }

    func sawMovement(_ answer: Bool) {
        send(.sawMovement(answer))
        send(.next)
    }

    /// Skip, or Continue on a step that cannot run.
    func skip() {
        guard case let .part(part) = plan.screen else { return }
        if let reason = obstacle(for: part) ?? unaskedReason(part) {
            send(.passOver(reason))
        } else {
            send(.next)
        }
    }

    func sawPicture(_ answer: Bool) {
        guard !answer else {
            send(.answer(.init(.pass, .ownerConfirmed)))
            return
        }
        // Media that an app holds is no fault of the camera, and a robot that sleeps has its
        // head down.
        if session.lastStatus?.mediaReleased == true {
            send(.answer(.init(.notChecked, .mediaInUse)))
        } else if !session.isAwake {
            send(.answer(.init(.notChecked, .asleep)))
        } else {
            send(.answer(.init(.problem, .ownerSawNoPicture)))
        }
    }

    func heardNothing() {
        send(.answer(.init(.problem, .robotHeardNothing)))
    }

    func heardSound(_ answer: Bool) {
        send(.answer(answer ? .init(.pass, .ownerConfirmed) : .init(.problem, .ownerHeardNothing)))
    }

    func cancel() {
        send(.cancel)
    }

    /// The faults of another robot do not belong in the report about this one.
    func noteFaults(_ faults: MotorFaults?) {
        guard let faults, session.robotCheckConnection == connection else { return }
        send(.faultsReported(faults))
    }

    // MARK: - What the steps watch

    func watchSleepPose() async {
        await RobotSenses.watchSleepPose(
            readPose: readPose,
            pollInterval: pollInterval,
            while: { !session.isAwake && plan.canRunMotors },
            update: { adopt(sleepPose: $0) }
        )
    }

    /// Not private: the tests put a robot with a motor out of place here.
    func adopt(sleepPose: SleepPoseCheck) {
        self.sleepPose = sleepPose
    }

    func listen() async {
        guard hearing == .listening else { return }
        let ticket = plan.ticket
        let answer = await RobotSenses.listen(readPose: readPose, pollInterval: pollInterval)
        guard plan.ticket == ticket else { return }
        hearing = answer
        switch answer {
        case .listening: break
        case .heard: send(.found(ticket: ticket, .init(.pass, .robotHeardVoice)))
        case .unsupported: send(.found(ticket: ticket, .init(.notChecked, .noMicrophoneReading)))
        }
    }

    func playTestSound() async {
        let ticket = plan.ticket
        await audio.playTestSound(session: session)
        guard plan.ticket == ticket else { return }
        wasSoundRefused = audio.errorMessage != nil
        guard !wasSoundRefused else { return }
        hasPlayedSound = true
    }
}

// MARK: - Running the plan

private extension RobotCheckModel {
    func send(_ event: RobotCheckPlan.Event) {
        let before = plan.screen
        let effects = plan.handle(event)
        if plan.screen != before {
            screenChanged(from: before)
        }
        for case let .move(motion, ticket) in effects {
            self.motion = Task {
                let outcome = await run(motion)
                noteFaults(session.reportedMotorFaults)
                send(.motionEnded(ticket: ticket, outcome))
            }
        }
    }

    func screenChanged(from old: RobotCheckPlan.Screen) {
        if old == .part(.camera) {
            stopCamera()
        }
        switch plan.screen {
        case .part(.camera): startCamera()
        case .report: report = makeReport()
        default: break
        }
    }

    func run(_ motion: RobotCheckPlan.Motion) async -> RobotCheckPlan.Outcome {
        guard session.robotCheckConnection == connection else { return .refused(.connectionLost) }
        switch motion {
        case .wake: return await session.wakeForCheck()
        case let .probe(index): return await probe(index)
        case .returnToStart:
            // No probe is sent before the pose is read, so there is always one.
            guard let startPose else { return .refused(.noMeasurement) }
            return await session.walkForCheck(to: startPose, duration: MotorProbe.moveDuration)
        case .sleep: return await session.sleepAfterCheck()
        }
    }

    func probe(_ index: Int) async -> RobotCheckPlan.Outcome {
        if startPose == nil {
            startPose = await session.currentPose()
            guard startPose != nil else { return .refused(.noMeasurement) }
            guard session.robotCheckConnection == connection else { return .refused(.connectionLost) }
        }
        let outcome = await session.walkForCheck(
            to: MotorProbe.targets[index], duration: MotorProbe.moveDuration
        )
        guard case .done = outcome else { return outcome }
        try? await Task.sleep(for: settleTime)
        return await .done(reading: measure())
    }

    /// The middle one of a few frames, or `nil` when one of them did not carry each motor.
    func measure() async -> MotorProbe.Reading? {
        guard let readPose else { return nil }
        var readings: [MotorProbe.Reading] = []
        for _ in 0 ..< MotorProbe.readingsPerPose {
            guard let reading = try? await MotorProbe.Reading(readPose()) else { return nil }
            readings.append(reading)
        }
        return .median(of: readings)
    }

    /// A camera that the robot session already holds is borrowed and never stopped: over the
    /// relay it is the connection that the robot's commands ride on.
    func startCamera() {
        guard session.hasCamera, let source = makeCamera() else { return }
        camera = source.session
        ownsCamera = source.isOwned
        if ownsCamera {
            source.session.start()
        }
    }

    func stopCamera() {
        if ownsCamera {
            camera?.stop()
        }
        camera = nil
        ownsCamera = false
    }

    /// Why a step that could run was passed over, when that is more than "skipped".
    func unaskedReason(_ part: RobotCheckPlan.Part) -> RobotCheckPlan.Reason? {
        part == .sound && wasSoundRefused ? .refused : nil
    }

    func makeReport() -> RobotCheckReport {
        let isSameRobot = session.robotCheckConnection == connection
        let status = isSameRobot ? session.lastStatus : nil
        let identity = session.connectedIdentity
        return RobotCheckReport(
            plan: plan,
            facts: .init(
                app: context.app.text,
                platform: context.platform,
                daemonVersion: isSameRobot ? identity?.daemonVersion : nil,
                robot: isSameRobot ? session.flavour : nil,
                link: IncidentJournalExport.linkName(for: session.link),
                motorFaults: status?.motorFaults,
                motorMode: status?.motorControlMode?.rawValue,
                fault: isSameRobot ? session.backendFault : nil,
                controlLoop: status?.controlLoop,
                incidents: context.journal?.incidents ?? [],
                privateValues: session.namesToRedact + [context.accountName].compactMap(\.self)
            ),
            date: context.now()
        )
    }
}

extension RobotCheckModel {
    nonisolated static var platform: String {
        #if os(iOS)
            let name = "iOS"
        #elseif os(visionOS)
            let name = "visionOS"
        #else
            let name = "macOS"
        #endif
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(name) \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}

#if DEBUG
    extension RobotCheckModel {
        /// Parked in a final state, with no robot behind it. `events` are the plan's own, so
        /// a preview cannot draw a state that the plan cannot reach.
        static func preview(
            session: RobotSession,
            events: [RobotCheckPlan.Event] = [],
            probes: [[Double]] = [],
            sleepPose: SleepPoseCheck = .reading,
            hearing: RobotHearing = .listening,
            hasPlayedSound: Bool = false,
            camera: CameraSession? = nil,
            audio: AudioSettingsModel = .preview(),
            context: ReportContext = ReportContext()
        ) -> RobotCheckModel {
            let model = RobotCheckModel(session: session, readPose: nil, context: context, audio: audio)
            _ = model.plan.handle(.begin)
            if !probes.isEmpty {
                _ = model.plan.handle(.runMotors(isAwake: true))
                for angles in probes {
                    let reading = MotorProbe.Reading(angles: angles)
                    _ = model.plan.handle(.motionEnded(ticket: model.plan.ticket, .done(reading: reading)))
                }
                _ = model.plan.handle(.motionEnded(ticket: model.plan.ticket, .done(reading: nil)))
            }
            for event in events {
                _ = model.plan.handle(event)
            }
            model.sleepPose = sleepPose
            model.hearing = hearing
            model.hasPlayedSound = hasPlayedSound
            model.camera = camera
            if model.plan.screen == .report {
                model.report = model.makeReport()
            }
            return model
        }
    }
#endif

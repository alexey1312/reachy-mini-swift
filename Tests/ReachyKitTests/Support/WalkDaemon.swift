import Foundation
@testable import ReachyKit

/// A daemon that does nothing until the walk says so.
///
/// Four requests wait on the wire: the walk to the first frame, the play, the sleep and the motors.
/// All the other requests get an answer at once.
final class WalkDaemon: @unchecked Sendable {
    enum Motion: String, Hashable, Comparable {
        case dance, neutral, sleep, walk
        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    enum Request: String, Hashable, Comparable {
        case list, motorsOff, play, sleep, walk
        static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    struct State: Hashable {
        var motions: [Motion] = []
        var waiting: [Request] = []
        /// Plays that nobody waits for: the client gave up, and the dataset still loads.
        var lateDances = 0
        var motorsAreOn = true
        /// The motors went off during a dance.
        var dropped = false
        /// Two motions wrote the head target at the same time.
        var overlapped = false
        var danced = false
        var slept = false
        var appRuns = false
        /// Each thing that a client asked this robot to do. A read is not here.
        var commands: Set<String> = []
    }

    typealias Answer = @Sendable (Result<String, any Error>) -> Void

    /// From 1.14.0 the daemon refuses a second motion.
    let refusesSecondMotion: Bool
    /// The relay answers a sleep at its end, and the LAN at its start.
    let answersSleepAtItsEnd: Bool
    let name: String

    private let lock = NSLock()
    private var current = State()
    private var running: [(uuid: String, motion: Motion)] = []
    private var waiting: [(request: Request, answer: Answer)] = []
    private var sleepAnswer: Answer?
    private var lastID = 0
    private var holdsNextList = false
    private var failsLists = false
    private var losesStopReplies = false
    private var holdsHandshakes = false
    private var heldHandshakes: [CheckedContinuation<Void, Never>] = []
    /// Dances that began after their play timed out.
    private var lateDances: Set<String> = []

    init(refusesSecondMotion: Bool, answersSleepAtItsEnd: Bool, name: String = "walk", appRuns: Bool = false) {
        self.name = name
        current.appRuns = appRuns
        self.refusesSecondMotion = refusesSecondMotion
        self.answersSleepAtItsEnd = answersSleepAtItsEnd
    }

    var version: String { refusesSecondMotion ? "1.15.1" : "1.11.0" }

    var state: State {
        lock.withLock {
            var state = current
            state.motions = running.map(\.motion).sorted()
            state.waiting = waiting.map(\.request).sorted()
            return state
        }
    }

    var uuids: Set<String> { lock.withLock { Set(running.map(\.uuid)) } }

    // MARK: - The client's side

    func ask(_ request: Request, answer: @escaping Answer) {
        lock.withLock {
            waiting.append((request, answer))
            if request != .list { current.commands.insert(request.rawValue) }
        }
    }

    func ask(_ request: Request) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            ask(request) { continuation.resume(with: $0) }
        }
    }

    /// The lock must be held. A motor that is off cannot drop the head a second time.
    private func cutMotors() {
        if current.motorsAreOn, running.contains(where: { $0.motion == .dance }) { current.dropped = true }
        current.motorsAreOn = false
    }

    /// The daemon starts a motion, or refuses it. The lock must be held.
    private func start(_ motion: Motion, isLate: Bool = false) -> String? {
        if !running.isEmpty {
            if refusesSecondMotion { return nil }
            if !isLate, running.contains(where: { !lateDances.contains($0.uuid) }) { current.overlapped = true }
        }
        lastID += 1
        let uuid = "\(motion.rawValue)-\(lastID)"
        running.append((uuid, motion))
        if isLate { lateDances.insert(uuid) }
        if motion == .dance { current.danced = true }
        return uuid
    }

    func neutral() -> Result<String, any Error> {
        lock.withLock { current.commands.insert("neutral")
            return start(.neutral).map { .success($0) } ?? .failure(ReachyKitError.moveBusy)
        }
    }

    func stop(_ uuid: String?) -> Bool {
        lock.withLock {
            current.commands.insert("stop")
            guard let index = running.firstIndex(where: { uuid == nil || $0.uuid == uuid }) else { return false }
            running.remove(at: index)
            return !losesStopReplies
        }
    }

    func note(_ command: String) { lock.withLock { _ = current.commands.insert(command) } }

    func stopApp() {
        lock.withLock {
            current.commands.insert("stop the app")
            current.appRuns = false
        }
    }

    /// The next read of the running moves waits, as on a network that is slow.
    func holdNextList() { lock.withLock { holdsNextList = true } }

    /// A weak network: each read of the running moves fails.
    func failLists() { lock.withLock { failsLists = true } }

    /// A weak network: a stop does its work, and its reply does not arrive.
    func loseStopReplies() { lock.withLock { losesStopReplies = true } }

    func holdHandshakes() { lock.withLock { holdsHandshakes = true } }

    func answerHandshakes() {
        let held = lock.withLock {
            defer { heldHandshakes = [] }
            holdsHandshakes = false
            return heldHandshakes
        }
        held.forEach { $0.resume() }
    }

    func handshake() async {
        await withCheckedContinuation { continuation in
            let holds = lock.withLock {
                if holdsHandshakes { heldHandshakes.append(continuation) }
                return holdsHandshakes
            }
            if !holds { continuation.resume() }
        }
    }

    func list() async throws -> Set<String> {
        if lock.withLock({ failsLists }) { throw URLError(.timedOut) }
        let holds = lock.withLock {
            defer { holdsNextList = false }
            return holdsNextList
        }
        if holds { _ = try await ask(.list) }
        return uuids
    }

    // MARK: - The walk's side

    /// The oldest waiting request of this kind reaches the daemon.
    func accept(_ request: Request) {
        let reply: (() -> Void)? = lock.withLock {
            guard let index = waiting.firstIndex(where: { $0.request == request }) else { return nil }
            let answer = waiting.remove(at: index).answer
            let motion: Motion
            switch request {
            case .list: return { answer(.success("")) }
            case .motorsOff:
                cutMotors()
                return { answer(.success("")) }
            case .play: motion = .dance
            case .sleep: motion = .sleep
            case .walk: motion = .walk
            }
            guard let uuid = start(motion) else { return { answer(.failure(ReachyKitError.moveBusy)) } }
            if motion == .sleep, answersSleepAtItsEnd {
                sleepAnswer = answer
                return nil
            }
            return { answer(.success(uuid)) }
        }
        reply?()
    }

    /// The client gives up on the play, and the daemon does not.
    func timeOutPlay(_ code: URLError.Code = .timedOut) {
        let answer: Answer? = lock.withLock {
            guard let index = waiting.firstIndex(where: { $0.request == .play }) else { return nil }
            current.lateDances += 1
            return waiting.remove(at: index).answer
        }
        answer?(.failure(URLError(code)))
    }

    func startLateDance() {
        lock.withLock {
            current.lateDances -= 1
            _ = start(.dance, isLate: true)
        }
    }

    func end(_ motion: Motion) {
        let answer: Answer? = lock.withLock {
            guard let index = running.firstIndex(where: { $0.motion == motion }) else { return nil }
            running.remove(at: index)
            guard motion == .sleep else { return nil }
            current.slept = true
            // `goto_sleep` cuts the motors itself, before it frees the slot (`backend/abstract.py`).
            cutMotors()
            defer { sleepAnswer = nil }
            return sleepAnswer
        }
        answer?(.success(""))
    }

    /// Frees each waiting task, so that a replay leaves nothing behind.
    func close() {
        let answers: [Answer] = lock.withLock {
            defer { waiting = []
                sleepAnswer = nil
            }
            return waiting.map(\.answer) + (sleepAnswer.map { [$0] } ?? [])
        }
        answers.forEach { $0(.failure(CancellationError())) }
    }
}

/// The LAN's half, written by hand from `RobotConnection+Moves` and `+Power`.
final class WalkLANClient: RobotAPIClient, MovePlaybackClient, RobotAppsClient, @unchecked Sendable {
    let daemon: WalkDaemon
    let hasLeadIn: Bool

    init(daemon: WalkDaemon, hasLeadIn: Bool = true) {
        self.daemon = daemon
        self.hasLeadIn = hasLeadIn
    }

    func handshake() async throws -> RobotConnection.Handshake {
        await daemon.handshake()
        return try await .init(
            identity: .init(hardwareID: daemon.name, name: daemon.name, daemonVersion: daemon.version),
            status: daemonStatus()
        )
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        .preview(motorMode: daemon.state.motorsAreOn ? .enabled : .disabled, version: daemon.version)
    }

    func wakeUp() async throws -> String { throw URLError(.unsupportedURL) }
    func gotoSleep() async throws -> String { try await daemon.ask(.sleep) }

    func setMotorMode(_: Components.Schemas.MotorControlMode) async throws { _ = try await daemon.ask(.motorsOff) }

    func gotoStart(dataset _: String, move _: String, duration _: Double) async throws -> String? {
        // The daemon answers 200 to a refused `goto`, and `waitForLeadIn` then throws `moveBusy`.
        // The walk uses a duration of zero, where that check cannot run, so the refusal comes from here.
        hasLeadIn ? try await daemon.ask(.walk) : nil
    }

    func playMove(dataset _: String, move _: String) async throws -> String { try await daemon.ask(.play) }
    func gotoNeutral(duration _: Double) async throws -> String { (try? daemon.neutral().get()) ?? "refused" }
    func runningMoveUUIDs() async throws -> Set<String> { try await daemon.list() }
    func stopMove(uuid: String) async throws { if !daemon.stop(uuid) { throw URLError(.badServerResponse) } }
    func stopSound() async throws { daemon.note("stop the sound") }
    func currentAppStatus() async throws -> RobotAppStatus? { daemon.state.appRuns ? .preview(.running) : nil }
    func stopCurrentApp() async throws { daemon.stopApp() }
    func stopDaemon(gotoSleep _: Bool) async throws { daemon.note("stop the daemon") }
}

/// The robot's end of the relay. The client on top of it is the real `RemoteRobotConnection`.
final class WalkDataChannel: RemoteDataChannel, @unchecked Sendable {
    private struct Command: Decodable {
        var type: String?
        var id: Int?
    }

    let daemon: WalkDaemon
    private let stream: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation

    init(daemon: WalkDaemon) {
        self.daemon = daemon
        (stream, continuation) = AsyncStream.makeStream()
    }

    var isOpen: Bool { true }
    func messages() -> AsyncStream<String> { stream }
    func close() { continuation.finish() }

    func sendIfOpen(_ text: String) async throws -> Bool {
        try await send(text)
        return true
    }

    private func reading(_ name: String) -> String? {
        switch name {
        case "get_version": return #"{"version":"\#(daemon.version)"}"#
        case "get_hardware_id": return #"{"hardware_id":"walk"}"#
        case "get_state":
            let mode = daemon.state.motorsAreOn ? "enabled" : "disabled"
            return #"{"state":{"motor_mode":"\#(mode)","is_move_running":\#(!daemon.uuids.isEmpty)}}"#
        default: return nil
        }
    }

    func send(_ text: String) async throws {
        let command = try JSONDecoder().decode(Command.self, from: Data(text.utf8))
        if let id = command.id {
            continuation.yield(#"{"jsonrpc":"2.0","id":\#(id),"error":{"code":-32601,"message":"none"}}"#)
            return
        }
        let name = command.type ?? ""
        let output = continuation
        let answer: WalkDaemon.Answer = { result in
            switch result {
            case .success: output.yield(#"{"status":"ok","command":"\#(name)","completed":true}"#)
            case .failure: output.yield(#"{"error":"a move is already running","command":"\#(name)"}"#)
            }
        }
        if let reading = reading(name) {
            output.yield(reading)
            return
        }
        switch name {
        case "play_recorded_move": daemon.ask(.play, answer: answer)
        case "goto_sleep": daemon.ask(.sleep, answer: answer)
        case "set_motor_mode": daemon.ask(.motorsOff) { _ in output.yield(#"{"motor_mode":"disabled"}"#) }
        case "goto_target": answer(daemon.neutral())
        case "stop_move": output.yield(#"{"status":"ok","command":"stop_move","stopped":\#(daemon.stop(nil))}"#)
        default: output.yield(#"{"error":"unknown","command":"\#(name)"}"#)
        }
    }
}

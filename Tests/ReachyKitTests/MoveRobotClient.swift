import Foundation
@testable import ReachyKit

/// The daemon's move slot, as far as `RobotSession+Moves` can see it.
///
/// A file of its own because `RobotSessionMoveTests` is at SwiftLint's file
/// limit, and because two suites now drive it.
enum MoveProbe {
    case running(Set<String>)
    case failure
}

/// `LocalizedError` rather than a bare `Error`: the session funnels every
/// failure through `RobotSession.message(for:)`, which reads `errorDescription`
/// and otherwise reports Foundation's "The operation couldn't be completed"
/// sentence for a Swift error.
enum MoveFailure: Error, LocalizedError, CustomStringConvertible {
    case failed
    var description: String {
        "failed"
    }

    var errorDescription: String? {
        description
    }
}

final class MoveRobotClient: RobotAPIClient, MovePlaybackClient, @unchecked Sendable {
    private let lock = NSLock()
    private var nextUUID = 0
    private var running: [MoveProbe]
    private var activeUUID: String?
    var failStopMove = false
    var cancelStopMove = false
    var failStopSound = false
    var failGotoNeutral = false
    /// What a failing `gotoNeutral` throws, for the refusal a caller reads differently.
    var gotoNeutralFailure: any Error = MoveFailure.failed
    /// How long the parking `goto`'s reply takes. The relay answers only once the
    /// walk has finished, so there it is the whole parking.
    var neutralReplyDelay: Duration = .zero
    /// The play's reply never arrives. The daemon answers only after it has loaded
    /// the dataset, and it starts the move whether or not anybody still waits.
    var playTimeout: PlayTimeout?

    /// Whether this transport walks to the first frame with a `goto` of its own.
    var walksToStart = false
    /// The walk's own length, after which it leaves the list. `nil` never ends it.
    var walkDuration: Duration? = .zero
    var refusesWalk = false
    /// How long the play's reply takes; the move runs from the start of it.
    var playReplyDelay: Duration = .zero

    enum PlayTimeout {
        case afterStarting
        case beforeStarting
    }

    private(set) var listCalls = 0
    /// How often the running list was read — the connect-time adoption is the
    /// first, and a test that starts a move elsewhere waits for it to pass.
    private(set) var runningReads = 0
    private(set) var events: [String] = []
    private(set) var stopSoundCalls = 0
    private(set) var gotoNeutralCalls = 0
    private(set) var lastGotoUUID: String?

    private let awake: Bool

    init(running: [MoveProbe] = [], awake: Bool = true) {
        self.running = running
        self.awake = awake
    }

    /// The move task ends on its own — a dance that reached its last frame. The
    /// daemon pops the uuid in `wrap_coro`'s `finally`, so from here on
    /// `move/stop` for it is a `KeyError`.
    func finishMove() {
        lock.withLock { activeUUID = nil }
    }

    /// A move this session never asked for: the widget, another device, or a
    /// launch before this one.
    func startElsewhere(_ uuid: String) {
        lock.withLock { activeUUID = uuid }
    }

    private var status: Components.Schemas.DaemonStatus {
        let json = """
        {"robot_name":"testbot","state":"running","wireless_version":false,
         "desktop_app_daemon":false,"simulation_enabled":true,"mockup_sim_enabled":false,
         "backend_status":{"motor_control_mode":"\(awake ? "enabled" : "disabled")","error":null}}
        """
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(Components.Schemas.DaemonStatus.self, from: Data(json.utf8))
    }

    func handshake() async throws -> RobotConnection.Handshake {
        .init(identity: .init(hardwareID: "hw", name: "testbot", daemonVersion: "1.9.0"), status: status)
    }

    func daemonStatus() async throws -> Components.Schemas.DaemonStatus {
        status
    }

    func wakeUp() async throws -> String {
        "wake"
    }

    func gotoSleep() async throws -> String {
        lock.withLock { events.append("sleep") }
        return "sleep"
    }

    func setMotorMode(_ mode: Components.Schemas.MotorControlMode) async throws {
        lock.withLock { events.append("motors:\(mode.rawValue)") }
    }

    func listMoves(dataset _: String) async throws -> [String] {
        lock.withLock { listCalls += 1 }
        return ["happy_move", "wave"]
    }

    func playMove(dataset: String, move: String) async throws -> String {
        let (uuid, timeout) = lock.withLock {
            nextUUID += 1
            if playTimeout != .beforeStarting {
                activeUUID = "move-\(nextUUID)"
            }
            events.append("play:\(dataset):\(move)")
            return ("move-\(nextUUID)", playTimeout)
        }
        if timeout != nil {
            throw URLError(.timedOut)
        }
        let delay = lock.withLock { playReplyDelay }
        if delay != .zero {
            try? await Task.sleep(for: delay)
        }
        return uuid
    }

    func gotoStart(dataset _: String, move: String, duration _: Double) async throws -> String? {
        guard walksToStart else { return nil }
        let uuid = "walk-\(move)"
        lock.withLock {
            events.append("walk:\(move)")
            if !refusesWalk {
                activeUUID = uuid
            }
        }
        if let walkDuration {
            Task {
                try? await Task.sleep(for: walkDuration)
                self.lock.withLock {
                    if self.activeUUID == uuid {
                        self.activeUUID = nil
                    }
                }
            }
        }
        return uuid
    }

    func gotoNeutral(duration _: Double) async throws -> String {
        let (uuid, shouldFail, delay) = lock.withLock {
            nextUUID += 1
            activeUUID = "goto-\(nextUUID)"
            lastGotoUUID = activeUUID
            gotoNeutralCalls += 1
            events.append("goto:\(activeUUID!)")
            return (activeUUID!, failGotoNeutral, neutralReplyDelay)
        }
        if shouldFail {
            throw gotoNeutralFailure
        }
        // Filed on the daemon already; only the reply is still on its way.
        if delay != .zero {
            try? await Task.sleep(for: delay)
        }
        return uuid
    }

    func runningMoveUUIDs() async throws -> Set<String> {
        let probe = lock.withLock {
            runningReads += 1
            return running.isEmpty ? MoveProbe.running(activeUUID.map { [$0] } ?? []) : running.removeFirst()
        }
        switch probe {
        case let .running(uuids): return uuids
        case .failure: throw MoveFailure.failed
        }
    }

    /// A refused stop leaves the move running, which is the whole difference
    /// between a robot that would not listen and one that had already finished.
    func stopMove(uuid: String) async throws {
        let refusal: Error? = lock.withLock {
            events.append("stop:\(uuid)")
            if cancelStopMove {
                return CancellationError()
            }
            return failStopMove ? MoveFailure.failed : nil
        }
        if let refusal {
            throw refusal
        }
        // By uuid, as the daemon does it: a stop names one task and ends no other.
        lock.withLock {
            if activeUUID == uuid {
                activeUUID = nil
            }
        }
    }

    func stopSound() async throws {
        let shouldFail = lock.withLock {
            stopSoundCalls += 1
            events.append("sound")
            return failStopSound
        }
        if shouldFail {
            throw MoveFailure.failed
        }
    }
}

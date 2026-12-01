import Foundation
import os
import ReachyKit
#if os(tvOS) || os(visionOS)
    @preconcurrency import LiveKitWebRTC
#else
    @preconcurrency import WebRTC
#endif

/// How a session over the relay gets its stream back, and when it stops trying.
///
/// **On the LAN a `.stalled` session probes for as long as the robot stays away**
/// (`scheduleProbe()`). Over the relay each probe is an ask to central, and central
/// rate-limits asks, so the relay probes `relayProbeLimit` times — waits of 15, 30 and
/// 60 s — and then gives up. Pollen's mobile app does the same: it retries a few times
/// and then tells the owner to switch the robot off and on. `recovery` tells the screen
/// which of the two it is.
///
/// **A probe that finds no robot on central spends nothing.** The carrier answers
/// `.waitingForProducer`, which stops the clock, and the robot's return to central is
/// what asks for a session. So the limit counts only probes that reached a robot and
/// did not connect.
///
/// Three more ways back, each for a case a stall does not cover:
/// a robot whose daemon stops (`robotIsStopping()`), a robot known to restart for
/// minutes (`extendRecovery(for:)`), and a link that died while the app was away
/// (`confirmLink(asking:)`). And one way out: `hangUpBeforeTermination(within:)`.
///
/// Every step is a note in the app's connection journal. The LAN writes none: its probe
/// goes on for ever, and a note a minute would push every other incident out of the
/// journal's fifty.
///
/// A file of its own because `CameraSession.swift` is at SwiftLint's length limit.
public extension CameraSession {
    /// Where a `.stalled` session over the relay stands.
    enum Recovery: Equatable, Sendable {
        /// A probe is still to come. The screen says "Reconnecting…" and keeps Try again.
        case reconnecting
        /// The probes are spent. The screen asks for the robot to be switched off and on,
        /// and keeps Try again.
        case gaveUp
    }

    /// Nil outside `.stalled`, and on the LAN, whose probe has no limit.
    var recovery: Recovery? {
        phase == .stalled ? recoveryPlan.standing : nil
    }

    /// Lets the probes of this outage go on past their limit until `duration` from now.
    ///
    /// For a robot that is known to be away for minutes — a daemon update over the relay,
    /// after which the robot restarts. The probes keep their spacing, at most a minute
    /// apart, so the extension costs central one ask a minute at most, and none while the
    /// robot is absent from it. The first probe that stalls after the deadline gives up as
    /// usual.
    ///
    /// The extension lasts until the stream connects or the session stops. A second call
    /// can only move the deadline later. A session that has already given up starts to
    /// probe again, after the longest wait. Try again keeps the extension, because the
    /// outage is the same.
    ///
    /// Nothing happens on the LAN, whose probe has no limit to extend.
    func extendRecovery(for duration: Duration) {
        guard isStarted, recoveryPlan.probeLimit != nil else { return }
        let until = ContinuousClock.now + duration
        recoveryPlan.extendedUntil = max(until, recoveryPlan.extendedUntil ?? until)
        note("The camera can try again for \(Self.seconds(duration)) s past its limit, because the robot restarts.")
        guard phase == .stalled, recoveryPlan.standing == .gaveUp else { return }
        scheduleProbe()
    }

    /// Back in the foreground: asks the robot one cheap question, and dials again when it
    /// stays silent.
    ///
    /// A stream that the app left in the background can be dead while it still reads
    /// `.streaming`: the peer connection reports `failed` only once ICE consent fails, about
    /// 30 s after the path went. `ask` answers true for a reply, false for silence, and
    /// nil for no verdict. Silence counts as the peer's own `failed`, so the redial spends
    /// the same one quick retry and hangs up with `client_redial`.
    ///
    /// Only a session that streams with its data channel open asks. The ask takes up to
    /// the reply budget, so the verdict counts only for the peer that was asked.
    func confirmLink(asking ask: @Sendable () async -> Bool?) async {
        guard isStarted, phase == .streaming, dataChannel.isOpen, let peer = peerConnection, await ask() == false,
              !Task.isCancelled, isStarted, phase == .streaming, peer === peerConnection else { return }
        note("The robot did not answer over the data channel after the app came back. The camera dials again.")
        negotiationStalled()
    }

    /// The app is about to end: sends the robot the `client_stop` hang-up, and waits for it
    /// at most `budget`.
    ///
    /// Without it, daemon 1.13.0 keeps the session while its peer link looks live, and
    /// refuses the next one as `robot_busy_local` for up to 12 s — the next launch of this
    /// very app.
    ///
    /// **The hang-up runs off the main actor, and the wait keeps the main run loop going.**
    /// This runs on the main thread, which the termination holds. `stop()` hangs up from a
    /// task on the main actor, which would not start before this returns, so the hang-up
    /// here is a detached task of its own. Over the relay it is a POST whose token comes
    /// from `HFAccount`, which is on the main actor, so the wait runs the main run loop in
    /// short slices instead of blocking it, until the hang-up is sent or the budget is spent.
    /// A termination does not wait longer than that.
    ///
    /// `stop()` still sends its own hang-up, after this one, and the carrier ignores it:
    /// the relay has no session left to end, and the LAN socket is already closed.
    func hangUpBeforeTermination(within budget: Duration = .seconds(2)) {
        guard isStarted else { return }
        let signaling = signaling
        let sent = OSAllocatedUnfairLock(initialState: false)
        // `stop()` chains its own hang-up after `ending`, so with this hang-up there it
        // starts only after this one returned. Otherwise it could reach the carrier first
        // and take the session, this one would find none and return at once, and the
        // wait would end while the real hang-up was still on its way.
        ending = Task.detached {
            await signaling.disconnect(.stop)
            sent.withLock { $0 = true }
        }
        stop()
        let deadline = ContinuousClock.now + budget
        while !sent.withLock({ $0 }), ContinuousClock.now < deadline {
            let ran = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
            if !ran {
                // A run loop with nothing to serve returns at once; this keeps the wait from spinning.
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
    }
}

// MARK: - The plan behind it

/// The relay's limit on probes, the extension of one outage, and where each step is
/// written down. The LAN has none of these.
struct RecoveryPlan {
    /// How many probes may stall before the session gives up. Nil for no limit: the LAN's.
    var probeLimit: Int?
    /// Until when probes go on past the limit, for an outage that `extendRecovery(for:)`
    /// was told about.
    var extendedUntil: ContinuousClock.Instant?
    /// What the last stall decided, while a limit applies.
    var standing: CameraSession.Recovery?
    /// Where each step is written down: the app's connection journal, or a test's own.
    var journal: ConnectionJournal?

    /// The stream is back, or the session stopped.
    mutating func endOutage() {
        extendedUntil = nil
        standing = nil
    }
}

extension CameraSession {
    /// How many probes over the relay may stall before the session gives up. With the
    /// doubling wait that is 15, 30 and 60 s, a little over three minutes with the
    /// deadlines, and at most three asks to central.
    static let relayProbeLimit = 3

    /// Over the relay: the LAN's first wait, a limit, and the app's journal.
    func adoptRelayRecovery() {
        probeDelay = Self.defaultProbeDelay
        recoveryPlan = RecoveryPlan(probeLimit: Self.relayProbeLimit, journal: .shared)
    }

    /// Whether a probe follows this stall, and, where a limit applies, what the screen
    /// says. `stalledProbes` counts the probes of this outage that stalled; `wait` is the
    /// wait before the next one.
    func mayProbe(after stalledProbes: Int, waiting wait: Duration) -> Bool {
        guard let limit = recoveryPlan.probeLimit else { return true }
        let isExtended = recoveryPlan.extendedUntil.map { ContinuousClock.now < $0 } ?? false
        guard stalledProbes < limit || isExtended else {
            recoveryPlan.standing = .gaveUp
            note("The camera stopped trying after \(stalledProbes) probe(s) that did not connect.")
            return false
        }
        recoveryPlan.standing = .reconnecting
        let which = stalledProbes < limit
            ? "probe \(stalledProbes + 1) of \(limit)"
            : "probe \(stalledProbes + 1), past the limit of \(limit)"
        note("The camera tries again in \(Self.seconds(wait)) s, \(which).")
        return true
    }

    /// The carrier failed: central refused the stream, or the ask, or it is away.
    ///
    /// During a probe this is the probe not connecting, and it counts as one. A 503 from
    /// central that restarts must not take Try again and the probes after it away from a
    /// session that is only waiting for its robot. A refused token is spent the same way,
    /// and Try again then shows the refusal. Anywhere else it ends the session.
    func signalingFailed(_ message: String) {
        guard phase != .stalled else {
            note("A probe failed: \(message) The camera counts it as a probe that did not connect.")
            negotiationStalled()
            return
        }
        disarmDeadline()
        teardownPeer()
        dataChannel.close()
        poseChannel.close()
        phase = .failed(message)
    }

    /// Central or the robot ended the session and said why. A stall is tried again, a
    /// daemon that stops is waited for, and anything else is an ending, which fails the
    /// commands still waiting on the control channel.
    func remoteSessionEnded(_ end: RemoteSessionEnd) {
        // The robot's own watchdog gave up on this attempt — the same stall, seen from
        // the other end, and as worth one more try.
        if end.isNegotiationStall {
            negotiationStalled()
        } else if end.isRobotStopping {
            robotIsStopping()
        } else {
            // Somebody took the robot, or central refused: nothing further is coming, and
            // retrying is how two devices fight over a robot.
            disarmDeadline()
            dataChannel.close()
            poseChannel.close()
            phase = .failed(end.message)
        }
    }

    /// The robot ended the session because its daemon stops (`robot_stopping`).
    ///
    /// The daemon comes back, so this is a lull and not an ending: the session goes to
    /// `.stalled` and probes. It skips the quick retry, because a daemon that is stopping
    /// answers nothing, and the budget starts full, because this outage is a new one.
    ///
    /// A stop that ends a probe is not a new outage: it is that probe not connecting. A
    /// daemon that keeps restarting would otherwise refill the budget at every probe, and
    /// the session would never give up.
    func robotIsStopping() {
        guard isStarted else { return }
        let duringProbe = phase == .stalled
        // The robot already ended the session; a redial, because another one follows.
        unsubscribe(.redial)
        disarmDeadline()
        dataChannel.close()
        poseChannel.close()
        stalledAttempts = duringProbe ? stalledAttempts + 1 : Self.attemptsBeforeStalling
        note("The robot ended the camera session because its daemon stops. The camera waits, then tries again.")
        phase = .stalled
        scheduleProbe()
    }

    /// The peer connected. An outage that probed is over, and its extension with it.
    func outageEnded() {
        if recoveryPlan.standing != nil {
            let probe = stalledAttempts - Self.attemptsBeforeStalling + 1
            note("The camera streams again, on probe \(probe).")
        }
        recoveryPlan.endOutage()
    }

    func note(_ text: String) {
        recoveryPlan.journal?.note(text)
    }

    /// Whole seconds, for a note. A test's shortened waits read as 0.
    static func seconds(_ duration: Duration) -> Int64 {
        duration.components.seconds
    }
}

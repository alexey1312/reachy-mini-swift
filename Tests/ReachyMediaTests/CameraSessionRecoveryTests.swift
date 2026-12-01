import Foundation
import os
import ReachyKit
@testable import ReachyMedia
import Testing

/// How a session over the relay gets its stream back, and when it stops trying
/// (`CameraSession+Recovery.swift`).
///
/// The sessions here are dressed as the relay's: a limit on probes and a journal of the
/// test's own. Stalls are caused rather than waited out — the robot's own watchdog says so
/// at once (`ice_negotiation_timeout`) — except where the deadline is the subject. Where
/// two branches end in the same state and differ only in when, the duration is the
/// assertion, as in `CameraSessionNegotiationTests`.
@MainActor
@Suite("Camera session recovery", .serialized, .timeLimit(.minutes(1)))
struct CameraSessionRecoveryTests {
    private static let stall: Duration = .milliseconds(300)
    private static let patience: Duration = .seconds(30)
    private static let watchdog = SignalingEvent.sessionEnded(reason: "ice_negotiation_timeout")

    private func relaySession(
        _ signaling: some RobotSignaling,
        deadline: Duration,
        probeDelay: Duration,
        limit: Int = CameraSession.relayProbeLimit,
        journal: ConnectionJournal = ConnectionJournal()
    ) -> CameraSession {
        let session = CameraSession(signaling: signaling, negotiationDeadline: deadline)
        session.probeDelay = probeDelay
        session.recoveryPlan = RecoveryPlan(probeLimit: limit, journal: journal)
        return session
    }

    /// The first attempt and its quick retry, both stalled by the robot's watchdog.
    private func stallTwice(_ signaling: ScriptedSignaling) async {
        await waitUntil("subscribed") { await signaling.subscriptions == 1 }
        await signaling.deliver(Self.watchdog)
        await waitUntil("the attempt is started over") { await signaling.subscriptions == 2 }
        await signaling.deliver(Self.watchdog)
    }

    private func notes(_ journal: ConnectionJournal) -> [String] {
        journal.incidents.compactMap(\.detail)
    }

    // MARK: - The limit

    /// Nothing answers at all, so every attempt and every probe ends on the deadline.
    @Test("over the relay a stalled session probes three times, then gives up")
    func probesThreeTimesThenGivesUp() async throws {
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.stall, probeDelay: .milliseconds(50))
        session.start()
        defer { session.stop() }

        await waitUntil("the stall is reported") { session.phase == .stalled }
        #expect(session.recovery == .reconnecting)
        await waitUntil("the probes are spent") { session.recovery == .gaveUp }

        // Two attempts and three probes, one subscription each.
        #expect(await signaling.subscriptions == 5)
        // Longer than the next wait and its deadline together: nothing follows.
        try await Task.sleep(for: .seconds(1))
        #expect(await signaling.subscriptions == 5)
        #expect(session.phase == .stalled)
        #expect(session.deadlineTask == nil)
    }

    /// Measured from the stall the test causes, because the wrong branch probes again
    /// too — only sooner.
    @Test("the relay's probes keep the doubling wait, and each one is written down")
    func probesKeepTheDoublingWait() async {
        let first: Duration = .milliseconds(300)
        let journal = ConnectionJournal()
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: first, journal: journal)
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("probe 1 subscribes") { await signaling.subscriptions == 3 }
        await signaling.deliver(Self.watchdog)
        await waitUntil("probe 2 subscribes") { await signaling.subscriptions == 4 }

        let stalled = ContinuousClock.now
        await signaling.deliver(Self.watchdog)
        await waitUntil("probe 3 subscribes") { await signaling.subscriptions == 5 }
        // A sleep is never early, so the right branch cannot come in under this.
        #expect(ContinuousClock.now - stalled >= first * 4)

        await signaling.deliver(Self.watchdog)
        await waitUntil("the probes are spent") { session.recovery == .gaveUp }
        let notes = notes(journal)
        for probe in 1 ... 3 {
            #expect(notes.contains { $0.contains("probe \(probe) of 3") }, "probe \(probe)")
        }
        #expect(notes.contains { $0.contains("stopped trying after 3 probe(s)") })
    }

    /// Try again is the reader's own ask, so the whole budget comes back: the quick
    /// retry, and the probes after it.
    @Test("Try again refills the relay's probes")
    func retryRefillsTheProbes() async {
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: .milliseconds(50), limit: 1)
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("probe 1 subscribes") { await signaling.subscriptions == 3 }
        await signaling.deliver(Self.watchdog)
        await waitUntil("the probe is spent") { session.recovery == .gaveUp }

        session.retry()
        #expect(session.phase == .connecting)
        #expect(session.recovery == nil)
        await waitUntil("a fresh subscription") { await signaling.subscriptions == 4 }
        await signaling.deliver(Self.watchdog)
        await waitUntil("a quick retry") { await signaling.subscriptions == 5 }
        await signaling.deliver(Self.watchdog)
        await waitUntil("the stall is reported") { session.phase == .stalled }
        #expect(session.recovery == .reconnecting)
        await waitUntil("a probe follows") { await signaling.subscriptions == 6 }
    }

    @Test("the LAN probes without a limit, the relay with one")
    func onlyTheRelayHasALimit() throws {
        let lan = try CameraSession(address: RobotAddress(host: "192.168.1.42"))
        #expect(lan.probeDelay == CameraSession.defaultProbeDelay)
        #expect(lan.recoveryPlan.probeLimit == nil)
        #expect(lan.recoveryPlan.journal == nil)

        let relay = CameraSession(signaling: ScriptedSignaling())
        #expect(relay.probeDelay == CameraSession.defaultProbeDelay)
        #expect(relay.recoveryPlan.probeLimit == 3)
        #expect(relay.recoveryPlan.journal === ConnectionJournal.shared)
    }

    // MARK: - A daemon that stops

    /// The wrong branch — the stall's — would end in a probe as well, but after a quick
    /// retry sent at once to a daemon that answers nothing.
    @Test("a robot whose daemon stops is a lull that probes, not an ending")
    func robotStoppingIsALull() async {
        let first: Duration = .milliseconds(400)
        let journal = ConnectionJournal()
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: first, journal: journal)
        session.start()
        defer { session.stop() }
        await waitUntil("subscribed") { await signaling.subscriptions == 1 }

        let stopped = ContinuousClock.now
        await signaling.deliver(.sessionEnded(reason: "robot_stopping"))
        await waitUntil("the lull is shown") { session.phase == .stalled }
        #expect(session.recovery == .reconnecting)
        await waitUntil("a probe subscribes") { await signaling.subscriptions == 2 }
        #expect(ContinuousClock.now - stopped >= first)
        #expect(await signaling.hangUps == [.redial])
        #expect(notes(journal).contains { $0.contains("its daemon stops") })
    }

    // MARK: - A longer recovery

    @Test("an extended recovery probes past its limit")
    func extensionProbesPastTheLimit() async {
        let journal = ConnectionJournal()
        let signaling = ScriptedSignaling()
        let session = relaySession(
            signaling, deadline: Self.patience, probeDelay: .milliseconds(50), limit: 1, journal: journal
        )
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("probe 1 subscribes") { await signaling.subscriptions == 3 }

        session.extendRecovery(for: .seconds(30))
        await signaling.deliver(Self.watchdog)
        await waitUntil("a probe past the limit") { await signaling.subscriptions == 4 }
        #expect(session.recovery == .reconnecting)
        #expect(notes(journal).contains { $0.contains("probe 2, past the limit of 1") })
    }

    @Test("an extension ends at its deadline")
    func extensionEndsAtItsDeadline() async throws {
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: .milliseconds(50), limit: 1)
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("probe 1 subscribes") { await signaling.subscriptions == 3 }

        session.extendRecovery(for: .milliseconds(50))
        try await Task.sleep(for: .milliseconds(100))
        await signaling.deliver(Self.watchdog)
        await waitUntil("the probe is spent") { session.recovery == .gaveUp }
        try await Task.sleep(for: .milliseconds(300))
        #expect(await signaling.subscriptions == 3)
    }

    /// The daemon update that a later change starts over the relay can outlast the
    /// probes, so an extension that arrives late still has to bring them back.
    @Test("a session that gave up probes again once its recovery is extended")
    func extensionRevivesASessionThatGaveUp() async {
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: .milliseconds(50), limit: 1)
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("probe 1 subscribes") { await signaling.subscriptions == 3 }
        await signaling.deliver(Self.watchdog)
        await waitUntil("the probe is spent") { session.recovery == .gaveUp }

        session.extendRecovery(for: .seconds(30))
        #expect(session.recovery == .reconnecting)
        await waitUntil("a probe follows") { await signaling.subscriptions == 4 }
    }

    @Test("the LAN has no limit to extend")
    func lanIgnoresAnExtension() {
        let journal = ConnectionJournal()
        let session = CameraSession(signaling: ScriptedSignaling(), negotiationDeadline: Self.patience)
        session.recoveryPlan.journal = journal
        session.start()
        defer { session.stop() }

        session.extendRecovery(for: .seconds(30))

        #expect(session.recoveryPlan.extendedUntil == nil)
        #expect(journal.incidents.isEmpty)
    }

    @Test("a probe that connects ends the outage and its extension")
    func connectingEndsTheOutage() async throws {
        let journal = ConnectionJournal()
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: Self.stall, journal: journal)
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("the stall is reported") { session.phase == .stalled }
        session.extendRecovery(for: .seconds(30))
        await waitUntil("a probe subscribes") { await signaling.subscriptions == 3 }

        let robot = LoopbackRobot()
        defer { robot.close() }
        let wire = SignalingWire(signaling: signaling, robot: robot)
        await wire.connect()
        defer { wire.cut() }
        try await signaling.deliver(.offer(sessionID: "s3", sdp: robot.offer()))
        await waitUntil("the probe streams") { session.phase == .streaming }

        #expect(session.recoveryPlan.extendedUntil == nil)
        #expect(session.recoveryPlan.standing == nil)
        #expect(notes(journal).contains { $0.contains("streams again, on probe 1") })
    }

    // MARK: - Back in the foreground

    /// A session that streams, with its data channel open, against a robot in this process.
    private func stream(
        _ session: CameraSession,
        from robot: LoopbackRobot,
        over signaling: ScriptedSignaling
    ) async throws {
        session.start()
        await waitUntil("subscribed") { await signaling.subscriptions == 1 }
        try await signaling.deliver(.offer(sessionID: "s1", sdp: robot.offer()))
        await waitUntil("the session streams") { session.phase == .streaming }
        await waitUntil("the control channel opens") { session.dataChannel.isOpen }
    }

    @Test("a link that stays silent after the app comes back dials again")
    func silentLinkRedials() async throws {
        let robot = LoopbackRobot()
        defer { robot.close() }
        let signaling = ScriptedSignaling()
        let wire = SignalingWire(signaling: signaling, robot: robot)
        await wire.connect()
        defer { wire.cut() }
        let journal = ConnectionJournal()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: Self.patience, journal: journal)
        defer { session.stop() }
        try await stream(session, from: robot, over: signaling)

        await session.confirmLink { false }

        #expect(session.phase == .connecting)
        await waitUntil("a new subscription") { await signaling.subscriptions == 2 }
        await waitUntil("hung up to redial") { await signaling.hangUps == [.redial] }
        #expect(notes(journal).contains { $0.contains("did not answer") })
    }

    @Test("a link that answers, or says nothing either way, is left alone")
    func answeringLinkIsLeftAlone() async throws {
        let robot = LoopbackRobot()
        defer { robot.close() }
        let signaling = ScriptedSignaling()
        let wire = SignalingWire(signaling: signaling, robot: robot)
        await wire.connect()
        defer { wire.cut() }
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: Self.patience)
        defer { session.stop() }
        try await stream(session, from: robot, over: signaling)

        await session.confirmLink { true }
        await session.confirmLink { nil }

        #expect(session.phase == .streaming)
        #expect(await signaling.subscriptions == 1)
        #expect(await signaling.disconnects == 0)
    }

    /// A session that is not streaming is healing itself already, and an ask on a closed
    /// channel would time a negotiation rather than the robot.
    @Test("only a stream is checked")
    func onlyAStreamIsChecked() async {
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: Self.patience)
        session.start()
        defer { session.stop() }
        await waitUntil("subscribed") { await signaling.subscriptions == 1 }

        let asked = OSAllocatedUnfairLock(initialState: false)
        await session.confirmLink {
            asked.withLock { $0 = true }
            return false
        }

        #expect(asked.withLock { $0 } == false)
        #expect(session.phase == .connecting)
        #expect(await signaling.subscriptions == 1)
    }

    // MARK: - Termination

    /// Read without a suspension: an `await` here would let the session's own hang-up
    /// run, and a hang-up that was never waited for would pass.
    @Test("termination hangs up as a stop before it returns")
    func terminationHangsUp() {
        let recorder = HangUpRecorder()
        let session = CameraSession(signaling: recorder, negotiationDeadline: Self.patience)
        session.start()

        session.hangUpBeforeTermination(within: .seconds(5))

        #expect(recorder.hangUps == [.stop])
        #expect(session.isRunning == false)
    }

    /// The bound is the assertion: the hang-up never arrives in time, and a wait without
    /// one would hold the termination for the full five seconds.
    @Test("termination waits for a slow hang-up no longer than its bound")
    func terminationIsBounded() {
        let recorder = HangUpRecorder(delay: .seconds(5))
        let session = CameraSession(signaling: recorder, negotiationDeadline: Self.patience)
        session.start()

        let started = ContinuousClock.now
        session.hangUpBeforeTermination(within: .milliseconds(300))
        let waited = ContinuousClock.now - started

        #expect(waited >= .milliseconds(300))
        #expect(waited < .seconds(3))
        #expect(recorder.hangUps.isEmpty)
    }

    @Test("a session that never started has nothing to hang up")
    func unstartedSessionHangsUpNothing() {
        let recorder = HangUpRecorder()
        let session = CameraSession(signaling: recorder, negotiationDeadline: Self.patience)

        session.hangUpBeforeTermination(within: .seconds(1))

        #expect(recorder.hangUps.isEmpty)
    }
}

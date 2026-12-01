import Foundation
import ReachyKit
@testable import ReachyMedia
import Testing

/// What ends a probe over the relay, other than a stall: a carrier that fails, and a
/// daemon that stops again. Each one is that probe not connecting, so it spends the
/// probe and leaves Try again, and nothing refills the budget (`CameraSession+Recovery.swift`).
@MainActor
@Suite("Camera session probe endings", .serialized, .timeLimit(.minutes(1)))
struct CameraSessionProbeEndingTests {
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

    /// A daemon that restarts again and again ends each probe with `robot_stopping`.
    /// That is the probe not connecting, not a new outage with a full budget.
    @Test("a stop that ends a probe spends that probe")
    func aStopDuringAProbeSpendsIt() async {
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: .milliseconds(50), limit: 1)
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("probe 1 subscribes") { await signaling.subscriptions == 3 }

        await signaling.deliver(.sessionEnded(reason: "robot_stopping"))

        await waitUntil("the probe is spent") { session.recovery == .gaveUp }
        #expect(await signaling.subscriptions == 3)
    }

    /// Central that restarts answers 503 for a while. A probe that meets it did not
    /// connect, and the session keeps its probes and its Try again.
    @Test("a probe that central refuses counts as a probe, and Try again stays")
    func aFailedProbeIsAStalledProbe() async {
        let journal = ConnectionJournal()
        let signaling = ScriptedSignaling()
        let session = relaySession(
            signaling, deadline: Self.patience, probeDelay: .milliseconds(50), journal: journal
        )
        session.start()
        defer { session.stop() }
        await stallTwice(signaling)
        await waitUntil("probe 1 subscribes") { await signaling.subscriptions == 3 }

        await signaling.deliver(.failed("Hugging Face answered HTTP 503."))

        await waitUntil("probe 2 subscribes") { await signaling.subscriptions == 4 }
        #expect(session.phase == .stalled)
        #expect(session.recovery == .reconnecting)
        #expect(notes(journal).contains { $0.contains("A probe failed") })
    }

    @Test("outside a probe a failed carrier still ends the session")
    func aFailedCarrierEndsAnAttempt() async {
        let signaling = ScriptedSignaling()
        let session = relaySession(signaling, deadline: Self.patience, probeDelay: .milliseconds(50))
        session.start()
        defer { session.stop() }
        await waitUntil("subscribed") { await signaling.subscriptions == 1 }

        await signaling.deliver(.failed("Hugging Face refused this session. Sign in again."))

        await waitUntil("the session ends") {
            session.phase == .failed("Hugging Face refused this session. Sign in again.")
        }
        #expect(session.recovery == nil)
    }
}

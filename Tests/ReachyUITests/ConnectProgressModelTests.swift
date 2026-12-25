import Foundation
import Observation
import ReachyKit
@testable import ReachyUI
import Testing

/// Every frame that the model showed, and how long each one stayed.
///
/// A stage stays for as little as 120 ms, and a poll cannot catch that on a loaded
/// runner. With every thread of the cooperative pool busy, the timer of the model and
/// the timer of the poll both fire late and in any order, so the stage was gone before
/// the poll looked again. Observation reports a change on the spot, before the new
/// value lands, so what this reads at that moment is the frame that goes.
@MainActor
private final class FrameLog {
    struct Frame {
        let phase: RobotSession.ConnectionPhase
        let holdsGate: Bool
        let stayed: Duration
    }

    private(set) var frames: [Frame] = []
    private let model: ConnectProgressModel
    private var since = ContinuousClock.now

    init(_ model: ConnectProgressModel) {
        self.model = model
        track()
    }

    /// The stages in the order they were shown, the one on screen included.
    var stages: [RobotSession.ConnectionPhase] {
        (frames.map(\.phase) + [model.displayed]).reduce(into: []) { stages, phase in
            if stages.last != phase {
                stages.append(phase)
            }
        }
    }

    /// How long the gate was held over this stage.
    func held(_ phase: RobotSession.ConnectionPhase) -> Duration {
        frames.filter { $0.phase == phase && $0.holdsGate }.reduce(.zero) { $0 + $1.stayed }
    }

    private func track() {
        withObservationTracking {
            _ = model.displayed
            _ = model.holdsGate
        } onChange: { [weak self] in
            MainActor.assumeIsolated { self?.note() }
        }
    }

    private func note() {
        let now = ContinuousClock.now
        frames.append(Frame(phase: model.displayed, holdsGate: model.holdsGate, stayed: now - since))
        since = now
        track()
    }
}

/// Project rule 7 says tests wait on conditions rather than durations, and it names
/// its own exception: where two paths end in the same state and differ only in how
/// long they take, the duration *is* the assertion. That is this whole suite. A held
/// stage and an immediate one both end with `displayed == phase`; asserting on the
/// value alone passes either way, and the bug — a dwell that silently stopped
/// holding — would sail through with nothing but `test_time` quietly shrunk.
///
/// So spans are measured on a `ContinuousClock`. A floor stays in milliseconds:
/// load only stretches a span, so it cannot fall under its floor. A ceiling
/// separates seconds from tens of seconds — the `expectTimeout` ratio — because a
/// loaded 3-core CI runner stretched a 100 ms walk to 1.47 s, and hundreds of
/// milliseconds of spacing left no headroom. Each bound below was checked by
/// mutating the branch it covers and watching the test go red before being trusted.
@MainActor
@Suite("ConnectProgressModel", .timeLimit(.minutes(1)))
struct ConnectProgressModelTests {
    private let identity = RobotIdentity.preview

    @Test("a zero dwell shows every phase synchronously and never holds the gate")
    func zeroDwellIsTransparent() {
        let model = ConnectProgressModel(dwell: .zero)

        model.observe(.connecting(.handshaking))
        #expect(model.displayed == .connecting(.handshaking))
        model.observe(.connecting(.checkingBackend(identity)))
        #expect(model.displayed == .connecting(.checkingBackend(identity)))
        model.observe(.connected(identity))
        #expect(model.displayed == .connected(identity))
        #expect(model.holdsGate == false)
    }

    @Test("the first phase of an attempt is shown at once")
    func firstPhaseIsImmediate() {
        let model = ConnectProgressModel(dwell: .milliseconds(300))

        model.observe(.connecting(.handshaking))

        // Nothing was on screen to be displaced, so there is no floor to respect.
        #expect(model.displayed == .connecting(.handshaking))
    }

    @Test("a stage that resolves instantly is still held on screen")
    func fastStagesAreHeld() async {
        let model = ConnectProgressModel(dwell: .milliseconds(300))
        model.observe(.connecting(.handshaking))

        let elapsed = await ContinuousClock().measure {
            model.observe(.connecting(.checkingBackend(identity)))
            await waitUntil("the second stage is shown", poll: .milliseconds(5)) {
                model.displayed == .connecting(.checkingBackend(identity))
            }
        }

        // Without the floor this resolves in the same tick — microseconds, not 200 ms.
        #expect(elapsed > .milliseconds(200))
    }

    @Test("every stage gets its turn rather than the newest one winning")
    func middleStageIsNotSkipped() async {
        let model = ConnectProgressModel(dwell: .milliseconds(120))
        model.observe(.connecting(.handshaking))
        let log = FrameLog(model)

        // Both arrive while the first stage still owns the screen. Newest-wins would
        // drop the middle one entirely, which is what makes the rail's second node
        // light up out of nowhere.
        model.observe(.connecting(.checkingBackend(identity)))
        model.observe(.connected(identity))

        await waitUntil("the attempt finishes", poll: .milliseconds(5)) { model.displayed == .connected(identity) }
        #expect(log.stages == [
            .connecting(.handshaking), .connecting(.checkingBackend(identity)), .connected(identity),
        ])
    }

    @Test("the gate is held past the final frame and then released")
    func gateOutlivesTheLastStage() async {
        // The ceiling is out of the way: a starved runner can spend all 1.5 s of it
        // before the last frame, and the model then lets go at once, as it should.
        let model = ConnectProgressModel(dwell: .milliseconds(150), maxHold: .seconds(30))
        model.observe(.connecting(.handshaking))
        let log = FrameLog(model)
        model.observe(.connected(identity))

        await waitUntil("the gate is released", poll: .milliseconds(5)) { model.holdsGate == false }
        #expect(model.displayed == .connected(identity))
        // The bug this catches is subtle and was in the first draft: releasing the
        // gate on the same tick the checkmarks are drawn means the root replaces the
        // gate before a single frame renders them.
        #expect(log.held(.connected(identity)) > .milliseconds(100))
    }

    @Test("the final frame is held even after the previous dwell elapsed")
    func settledStageStillHoldsTheFinalFrame() async {
        let model = ConnectProgressModel(dwell: .milliseconds(120), maxHold: .seconds(30))
        model.observe(.connecting(.handshaking))

        // This test distinguishes the immediate branch from the final-frame hold,
        // so elapsed time is the input under test: the previous stage must already
        // have earned its full dwell before the success arrives.
        try? await Task.sleep(for: .milliseconds(180))
        let log = FrameLog(model)
        model.observe(.connected(identity))

        #expect(model.holdsGate)
        await waitUntil("the final frame is released", poll: .milliseconds(5)) { model.holdsGate == false }
        #expect(model.displayed == .connected(identity))
        #expect(log.held(.connected(identity)) > .milliseconds(80))
    }

    @Test("a phase arriving during the trailing dwell is still shown")
    func trailingDwellDoesNotStrandALatePhase() async {
        let model = ConnectProgressModel(dwell: .milliseconds(150))
        model.observe(.connecting(.handshaking))
        model.observe(.connecting(.checkingBackend(identity)))

        await waitUntil("the second stage is shown", poll: .milliseconds(5)) {
            model.displayed == .connecting(.checkingBackend(identity))
        }
        // The drain is now inside its trailing dwell: the queue is empty but the
        // task is still alive, so this phase is queued rather than shown — and a
        // session settled on `.connected` never calls `observe` again. Releasing
        // the gate without looking back at the queue stranded it there for good,
        // with the gate showing "checking backend" over a connected robot.
        model.observe(.connected(identity))

        await waitUntil("the connected frame is shown", poll: .milliseconds(5)) {
            model.displayed == .connected(identity)
        }
        await waitUntil("the gate is released", poll: .milliseconds(5)) { model.holdsGate == false }
    }

    @Test("a failure is shown without waiting and drops what was queued")
    func failureBypassesTheDwell() {
        let model = ConnectProgressModel(dwell: .seconds(30))
        model.observe(.connecting(.handshaking))
        model.observe(.connecting(.checkingBackend(identity)))

        let failure = RobotSession.ConnectionPhase.connecting(.failed(.connect, message: "no route"))
        let elapsed = ContinuousClock().measure { model.observe(failure) }

        // Here the three assertions catch the wrong branch together rather than the
        // span carrying it alone: queued behind a 30 s dwell the failure is not
        // `displayed` yet either, and `holdsGate` is still set. Measured against the
        // mutant — `showsWithoutWaiting` returning false — which turns two of the
        // three red.
        #expect(elapsed < .seconds(5))
        #expect(model.displayed == failure)
        #expect(model.holdsGate == false)
    }

    @Test("a cancelled attempt releases the gate rather than stranding the reader")
    func resetReleasesTheGate() {
        let model = ConnectProgressModel(dwell: .seconds(30))
        model.observe(.connecting(.handshaking))
        model.observe(.connecting(.checkingBackend(identity)))
        #expect(model.holdsGate)

        model.reset()

        #expect(model.displayed == .idle)
        #expect(model.holdsGate == false)
    }

    @Test("the ceiling releases the gate however much was queued behind it")
    func maxHoldBoundsTheWholeWalk() async {
        // A loaded runner stretched this walk to 1.47 s, so the bound is 5 s and
        // the dwell 30 s: the mutant that sleeps the full dwell fails the bound
        // and `waitUntil`'s own 10 s deadline both.
        let model = ConnectProgressModel(dwell: .seconds(30), maxHold: .milliseconds(100))
        model.observe(.connecting(.handshaking))

        let elapsed = await ContinuousClock().measure {
            model.observe(.connecting(.checkingBackend(identity)))
            model.observe(.connected(identity))
            await waitUntil("the gate is released", poll: .milliseconds(5)) { model.holdsGate == false }
        }

        #expect(model.displayed == .connected(identity))
        #expect(elapsed < .seconds(5))
    }
}

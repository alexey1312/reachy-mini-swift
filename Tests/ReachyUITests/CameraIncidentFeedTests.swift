import Foundation
import ReachyKit
import ReachyMedia
@testable import ReachyUI
import Testing

/// The camera's phases walk through `.connecting` both on a first connect and on the
/// way back from a drop, so the feed has to remember which one it is in.
@Suite("Camera incident feed")
struct CameraIncidentFeedTests {
    /// Held by the suite, so that two identifiers cannot share a freed address.
    private let firstCamera = NSObject()
    private let secondCamera = NSObject()

    @Test("a first stream is not a recovery")
    func firstStreamIsQuiet() {
        var feed = CameraIncidentFeed()

        #expect(feed.report(from: nil, to: .connecting) == nil)
        #expect(feed.report(from: .connecting, to: .waitingForProducer) == nil)
        #expect(feed.report(from: .waitingForProducer, to: .connecting) == nil)
        #expect(feed.report(from: .connecting, to: .streaming) == nil)
    }

    @Test("a stream that drops dials again, and its return is a recovery")
    func redialThenRecovery() {
        var feed = CameraIncidentFeed()
        _ = feed.report(from: .connecting, to: .streaming)

        #expect(feed.report(from: .streaming, to: .connecting) == .init(.cameraRedial))
        #expect(feed.report(from: .connecting, to: .streaming) == .init(.cameraRecovered))
        // Recovered once: the next drop starts over.
        #expect(feed.isInterrupted == false)
    }

    @Test("a stall, a media server that did not start and an ending are each recorded")
    func endings() {
        var feed = CameraIncidentFeed()

        #expect(feed.report(from: .connecting, to: .stalled) == .init(.cameraStalled))
        #expect(feed.report(from: .stalled, to: .connecting) == nil)
        #expect(feed.report(from: .connecting, to: .mediaDidNotStart) == .init(.mediaDidNotStart))
        #expect(
            feed.report(from: .connecting, to: .failed("The robot is shutting down."))
                == .init(.sessionEnded, detail: "The robot is shutting down.")
        )
    }

    /// Over the relay a stall probes three times, and a probe that gets an offer walks
    /// through `.connecting` on its way back to `.stalled`. That is one outage, and the
    /// journal says so once; the next one, after a stream, is new.
    @Test("a probe that stalls too records nothing new")
    func probeStallIsTheSameOutage() {
        var feed = CameraIncidentFeed()
        _ = feed.report(from: .connecting, to: .stalled)

        #expect(feed.report(from: .stalled, to: .connecting) == nil)
        #expect(feed.report(from: .connecting, to: .stalled) == nil)
        #expect(feed.report(from: .stalled, to: .waitingForProducer) == nil)
        #expect(feed.report(from: .waitingForProducer, to: .stalled) == nil)

        #expect(feed.report(from: .stalled, to: .streaming) == .init(.cameraRecovered))
        #expect(feed.report(from: .streaming, to: .stalled) == .init(.cameraStalled))
    }

    @Test("a probe that gets through after a stall is a recovery")
    func probeRecovers() {
        var feed = CameraIncidentFeed()
        _ = feed.report(from: .connecting, to: .stalled)

        #expect(feed.report(from: .stalled, to: .streaming) == .init(.cameraRecovered))
    }

    @Test("a camera that goes away forgets the interruption")
    func goingAwayForgets() {
        var feed = CameraIncidentFeed()
        _ = feed.report(from: .connecting, to: .stalled)

        #expect(feed.report(from: .stalled, to: nil) == nil)
        #expect(feed.report(from: nil, to: .connecting) == nil)
        #expect(feed.report(from: .connecting, to: .streaming) == nil)
    }

    @Test("a stream of one camera into the connect of the next is not a redial")
    func replacedStreamIsNotARedial() {
        var feed = CameraIncidentFeed()
        let first = ObjectIdentifier(firstCamera)
        _ = feed.report(from: .init(camera: first, phase: .connecting), to: .init(camera: first, phase: .streaming))

        let replaced = feed.report(
            from: .init(camera: first, phase: .streaming),
            to: .init(camera: ObjectIdentifier(secondCamera), phase: .connecting)
        )
        #expect(replaced == nil)
    }

    @Test("the first stream of the next camera is not a recovery")
    func replacedStallIsForgotten() {
        var feed = CameraIncidentFeed()
        let first = ObjectIdentifier(firstCamera)
        let second = ObjectIdentifier(secondCamera)
        _ = feed.report(from: .init(camera: first, phase: .connecting), to: .init(camera: first, phase: .stalled))
        _ = feed.report(from: .init(camera: first, phase: .stalled), to: .init(camera: second, phase: .connecting))

        let streamed = feed.report(
            from: .init(camera: second, phase: .connecting),
            to: .init(camera: second, phase: .streaming)
        )
        #expect(streamed == nil)
    }

    @Test("a new camera that arrives already stalled is still recorded")
    func newCameraInABadPhase() {
        var feed = CameraIncidentFeed()

        let report = feed.report(
            from: .init(camera: nil, phase: nil),
            to: .init(camera: ObjectIdentifier(firstCamera), phase: .stalled)
        )
        #expect(report == .init(.cameraStalled))
    }
}

import Foundation
import ReachyDesign
import ReachyKit
import ReachyMedia
@testable import ReachyUI
import Testing

/// The stopped camera's caption, and the one case where its Try again asks first.
///
/// A reference shows one state of the caption, and the take-back dialog captures as
/// nothing, so the choice for each combination and the dialog's words are held here.
@Suite("Camera stop caption")
struct CameraStopCaptionTests {
    private static let app = "Conversation App"
    private static let appHoldsMedia = CameraRobotFacts(mediaReleased: true, runningApp: app)
    private static let releasedNoApp = CameraRobotFacts(mediaReleased: true)
    private static let appNotReleased = CameraRobotFacts(runningApp: app)

    private static let allFacts: [CameraRobotFacts] = [.unknown, appHoldsMedia, releasedNoApp, appNotReleased]
    private static let allRecoveries: [CameraSession.Recovery?] = [nil, .reconnecting, .gaveUp]
    private static let allPhases: [CameraSession.Phase] = [
        .connecting, .waitingForProducer, .streaming, .stalled, .mediaDidNotStart, .failed("closed"),
    ]

    // MARK: - Which phases have a caption

    @Test("a phase with no Try again has no caption, whatever the robot says")
    func onlyStoppedPhasesHaveACaption() {
        for phase in [CameraSession.Phase.connecting, .waitingForProducer, .streaming, .failed("closed")] {
            for facts in Self.allFacts {
                for recovery in Self.allRecoveries {
                    #expect(CameraStopCaption(phase: phase, recovery: recovery, robot: facts) == nil)
                }
            }
        }
    }

    // MARK: - The LAN

    @Test("a LAN stall with nothing released says what it always said")
    func lanStallIsUnchanged() {
        let caption = CameraStopCaption(phase: .stalled, recovery: nil, robot: .unknown)
        #expect(caption == .stalled)
        #expect(caption?.asksBeforeRetry == false)
    }

    @Test("released media that an app holds names the app and asks before Try again")
    func appHoldingReleasedMediaIsNamed() {
        let caption = CameraStopCaption(phase: .stalled, recovery: nil, robot: Self.appHoldsMedia)
        #expect(caption == .appHoldsMedia(app: Self.app))
        #expect(caption?.app == Self.app)
        #expect(caption?.asksBeforeRetry == true)
    }

    /// The app poll can be 15 s behind an app that started a moment ago, and a program
    /// that is not an app can release the media too. So released media asks with no app
    /// known, and its sentence names no app.
    @Test("released media with no app known says the camera is in use, and asks")
    func releasedWithNoAppAsks() {
        let caption = CameraStopCaption(phase: .stalled, recovery: nil, robot: Self.releasedNoApp)
        #expect(caption == .appHoldsMedia(app: nil))
        #expect(caption?.app == nil)
        #expect(caption?.asksBeforeRetry == true)
        #expect(caption.map { String(localized: $0.detail) } == String(localized: .reachy(
            // swiftlint:disable:next line_length
            "A program on the robot uses the camera and the audio directly. The video comes back when the program gives them back."
        )))
    }

    /// With the media up, the acquire does nothing to the app, so a running app is no
    /// reason to ask.
    @Test("a running app with the media not released does not change a LAN stall")
    func runningAppAloneIsNotTheCause() {
        let caption = CameraStopCaption(phase: .stalled, recovery: nil, robot: Self.appNotReleased)
        #expect(caption == .stalled)
        #expect(caption?.app == nil)
        #expect(caption?.asksBeforeRetry == false)
    }

    /// The acquire fails while the app holds the camera device, and the next Try again
    /// sends one more: that one can take the media back too. No probe follows this
    /// phase, so the caption does not promise the video back when the app lets go.
    @Test("a camera that did not start names the app that holds the released media")
    func mediaDidNotStartNamesTheHolder() {
        let didNotStart = String(localized: CameraStopCaption.mediaDidNotStart.detail)
        for (facts, app) in [(Self.appHoldsMedia, Self.app), (Self.releasedNoApp, nil)] {
            let held = CameraStopCaption(phase: .mediaDidNotStart, recovery: nil, robot: facts)
            #expect(held == .heldMediaDidNotStart(app: app))
            #expect(held?.app == app)
            #expect(held?.asksBeforeRetry == true)
            #expect(held.map { String(localized: $0.detail) } == didNotStart)
        }

        for facts in [CameraRobotFacts.unknown, Self.appNotReleased] {
            let caption = CameraStopCaption(phase: .mediaDidNotStart, recovery: nil, robot: facts)
            #expect(caption == .mediaDidNotStart)
            #expect(caption?.asksBeforeRetry == false)
        }
    }

    // MARK: - The relay

    @Test("a relay session still probing says so, with or without an app")
    func reconnectingIsUnchanged() {
        for facts in [CameraRobotFacts.unknown, Self.appNotReleased] {
            let caption = CameraStopCaption(phase: .stalled, recovery: .reconnecting, robot: facts)
            #expect(caption == .reconnecting)
            #expect(caption?.asksBeforeRetry == false)
        }
    }

    @Test("a relay session that gave up names the app that was running")
    func gaveUpNamesTheApp() {
        let caption = CameraStopCaption(phase: .stalled, recovery: .gaveUp, robot: Self.appNotReleased)
        #expect(caption == .gaveUp(app: Self.app))
        #expect(caption?.app == Self.app)
        // The relay acquires nothing, so Try again takes nothing from the app.
        #expect(caption?.asksBeforeRetry == false)
    }

    @Test("a relay session that gave up with no app known says what it said before")
    func gaveUpWithoutAnApp() {
        let caption = CameraStopCaption(phase: .stalled, recovery: .gaveUp, robot: .unknown)
        #expect(caption == .gaveUp(app: nil))
        #expect(caption?.app == nil)
        #expect(caption.map { String(localized: $0.detail) } == String(localized: .reachy(
            // swiftlint:disable:next line_length
            "The video connection did not come back after several tries. Switch the robot off and then on. Then try again."
        )))
    }

    /// Only a LAN status carries `media_released`, so this cannot arise over the relay
    /// today. Held anyway, because the order is the decision: the cause the robot names
    /// comes before the session's own count.
    @Test("an app that holds released media comes before the relay's recovery")
    func releasedMediaComesFirst() {
        for recovery in Self.allRecoveries {
            #expect(CameraStopCaption(phase: .stalled, recovery: recovery, robot: Self.appHoldsMedia)
                == .appHoldsMedia(app: Self.app))
        }
    }

    // MARK: - Try again

    @Test("Try again asks only when the media is released")
    func onlyHeldMediaAsks() {
        for phase in Self.allPhases {
            for recovery in Self.allRecoveries {
                for facts in Self.allFacts {
                    let caption = CameraStopCaption(phase: phase, recovery: recovery, robot: facts)
                    let stopped = phase == .stalled || phase == .mediaDidNotStart
                    let held = facts.mediaReleased
                    #expect((caption?.asksBeforeRetry ?? false) == (stopped && held))
                    #expect((caption?.confirmation != nil) == (stopped && held))
                }
            }
        }
    }

    @Test("the take-back dialog says what Try again does to the app")
    func takeBackCopy() throws {
        let caption = try #require(CameraStopCaption(phase: .stalled, recovery: nil, robot: Self.appHoldsMedia))
        let confirmation = try #require(caption.confirmation)
        #expect(String(localized: confirmation.title)
            == String(localized: .reachy("Take the camera back from the app?")))
        #expect(String(localized: confirmation.message) == String(localized: .reachy(
            // swiftlint:disable:next line_length
            "The app on the robot uses the camera and the audio now. If you take them back, the app can stop working."
        )))
        #expect(String(localized: confirmation.confirm) == String(localized: .reachy("Take the camera back")))
    }

    /// The title is runtime text: it is the caption's line of its own, and no sentence
    /// carries it, so every sentence stays in the catalogue.
    @Test("an app's title is a line of its own and in no sentence")
    func titleStaysOutOfTheSentences() {
        let named: [CameraStopCaption] = [
            .appHoldsMedia(app: Self.app), .heldMediaDidNotStart(app: Self.app), .gaveUp(app: Self.app),
        ]
        for caption in named {
            #expect(caption.app == Self.app)
            #expect(!String(localized: caption.detail).contains(Self.app))
            #expect(!String(localized: caption.title).contains(Self.app))
        }
        #expect(String(localized: CameraStopCaption.appHoldsMedia(app: Self.app).title)
            == String(localized: .reachy("Camera in use")))
        #expect(String(localized: CameraStopCaption.gaveUp(app: Self.app).detail)
            != String(localized: CameraStopCaption.gaveUp(app: nil).detail))
    }

    // MARK: - What the robot session says

    @Test("the facts name a busy app and read media_released off the status")
    @MainActor
    func factsFromTheSession() {
        let session = RobotSession.preview(
            status: .preview(mediaReleased: true),
            runningApp: .previewConversation
        )
        #expect(CameraRobotFacts(session: session)
            == CameraRobotFacts(mediaReleased: true, runningApp: RobotApp.previewConversation.title))
    }

    @Test("an app that finished or crashed holds nothing, and an unfamiliar state does")
    @MainActor
    func factsIgnoreAFinishedApp() {
        #expect(CameraRobotFacts(session: .preview(runningApp: .preview(.done))).runningApp == nil)
        #expect(CameraRobotFacts(session: .preview(runningApp: .previewCrashed)).runningApp == nil)
        #expect(CameraRobotFacts(session: .preview()).runningApp == nil)
        let pausing = RobotAppStatus(app: RobotApp.previewInstalled[0], state: .unknown("pausing"))
        #expect(CameraRobotFacts(session: .preview(runningApp: pausing)).runningApp
            == RobotApp.previewInstalled[0].title)
    }

    /// The relay synthesises a status with no `media_released`, and a LAN status
    /// without the field is a daemon that did not say.
    @Test("a status without the field reads as not released")
    @MainActor
    func absentFieldIsNotReleased() {
        #expect(!CameraRobotFacts(session: .preview()).mediaReleased)
        #expect(!CameraRobotFacts(session: .preview(status: .preview(mediaReleased: false))).mediaReleased)
        #expect(!CameraRobotFacts(session: .preview(status: nil)).mediaReleased)
        let relay = RobotSession.preview(address: nil, link: .remote, runningApp: .previewConversation)
        #expect(CameraRobotFacts(session: relay)
            == CameraRobotFacts(mediaReleased: false, runningApp: RobotApp.previewConversation.title))
    }
}

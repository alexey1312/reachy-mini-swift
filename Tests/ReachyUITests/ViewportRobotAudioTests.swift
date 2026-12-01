import ReachyKit
import ReachyMedia
@testable import ReachyUI
import Testing

/// The mute of the robot's sound, bridged the way `callMicVolume` is: the model holds
/// the flag, and every camera session it starts or adopts takes it. Beside
/// `ViewportModelTests` rather than inside it, so that file keeps to its subject.
@MainActor
@Suite("Viewport robot audio")
struct ViewportRobotAudioTests {
    private let lan = ViewportModel.Source.lan(RobotAddress(host: "127.0.0.1"))

    @Test("a mute reaches the camera session on screen, and an unmute follows it")
    func muteReachesTheSession() throws {
        let model = ViewportModel()
        model.setActive(true)
        model.attach(to: lan)
        model.setContent(.camera)
        let camera = try #require(model.cameraSession)
        #expect(!camera.isRobotAudioMuted)

        model.isRobotAudioMuted = true
        #expect(camera.isRobotAudioMuted)

        model.isRobotAudioMuted = false
        #expect(!camera.isRobotAudioMuted)
        model.detach()
    }

    /// A suspend drops a camera this model built, and the next one is a new session.
    /// The mute is the reader's, so it must not stay behind with the old one.
    @Test("a camera started after a mute starts muted, across a suspend")
    func muteSurvivesANewSession() throws {
        let model = ViewportModel()
        model.isRobotAudioMuted = true
        model.setActive(true)
        model.attach(to: lan)

        model.setContent(.camera)
        let first = try #require(model.cameraSession)
        #expect(first.isRobotAudioMuted)

        model.setActive(false)
        model.setActive(true)
        let second = try #require(model.cameraSession)
        #expect(second !== first)
        #expect(second.isRobotAudioMuted)
        model.detach()
    }

    /// Over the relay nothing here builds the session, so adoption is where the flag
    /// has to reach it — the same place the call's gain does.
    @Test("a borrowed camera takes the mute when it is adopted")
    func borrowedCameraTakesTheMute() {
        let camera = CameraSession.preview(.streaming)
        let model = ViewportModel()
        model.isRobotAudioMuted = true
        model.setActive(true)

        model.attach(to: .remote(camera, connection: .preview()))

        #expect(model.cameraSession === camera)
        #expect(camera.isRobotAudioMuted)
    }

    /// The relay's camera plays on every tab, so a mute kept from the last robot has to
    /// reach it before the Live tab opens, not when the viewport adopts it.
    @Test("a borrowed camera takes the mute before the viewport appears")
    func borrowedCameraTakesTheMuteWhileInactive() {
        let camera = CameraSession.preview(.streaming)
        let model = ViewportModel()
        model.isRobotAudioMuted = true

        model.attach(to: .remote(camera, connection: .preview()))

        #expect(model.cameraSession == nil)
        #expect(camera.isRobotAudioMuted)
        model.detach()
    }

    /// The viewport drops its reference to the relay's camera under the 3D model, and
    /// the camera goes on playing the robot's sound.
    @Test("the relay camera follows the mute while the viewport shows the 3D model")
    func muteReachesRelayInScene() {
        let camera = CameraSession.preview(.streaming)
        let model = ViewportModel()
        model.setActive(true)
        model.attach(to: .remote(camera, connection: .preview()))
        model.setContent(.scene)

        #expect(model.cameraSession == nil)
        model.isRobotAudioMuted = true
        #expect(camera.isRobotAudioMuted)
        model.isRobotAudioMuted = false
        #expect(!camera.isRobotAudioMuted)
        model.detach()
    }
}

import ReachyKit
@testable import ReachyMedia
@testable import ReachyUI
import Testing

/// The trace of `CallMicrophoneWalkTests.hidden`, on the real `ViewportModel` and `CameraSession`.
@MainActor
@Suite("A microphone that nobody sees")
struct HiddenMicrophoneTests {
    private func viewport(over camera: CameraSession) -> ViewportModel {
        let model = ViewportModel()
        model.setActive(true)
        model.attach(to: .remote(camera, connection: .preview()))
        return model
    }

    @Test("the 3D model takes the button away, and the microphone goes off")
    func sceneOverTheRelay() {
        let camera = CameraSession.preview(.streaming, micPermission: .granted, isMicEnabled: true)
        let model = viewport(over: camera)

        model.setContent(.scene)

        #expect(model.cameraSession == nil)
        #expect(!camera.isMicEnabled)
    }

    @Test("another tab takes the button away, and the microphone goes off")
    func suspendOverTheRelay() {
        let camera = CameraSession.preview(.streaming, micPermission: .granted, isMicEnabled: true)
        let model = viewport(over: camera)

        model.setActive(false)

        #expect(model.cameraSession == nil)
        #expect(!camera.isMicEnabled)
    }

    @Test("a call ends when the 3D model takes the camera away")
    func noCameraEndsTheCall() {
        #expect(RootCallLifecycle.mustEnd(hasTarget: true, isAwake: true, camera: nil))
        #expect(RootCallLifecycle.mustEnd(hasTarget: true, isAwake: true, camera: .stalled))
        #expect(!RootCallLifecycle.mustEnd(hasTarget: true, isAwake: true, camera: .streaming))
        #expect(!RootCallLifecycle.mustEnd(hasTarget: true, isAwake: true, camera: .connecting))
    }
}

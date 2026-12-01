import ReachyDesign
import ReachyKit
import ReachyTeleop
import SwiftUI

/// The live view of the robot with nothing around it — the renderer, and whatever
/// stands in for it while there is none.
///
/// Split out of `ViewportView` because the chrome does not survive the trip: a
/// segmented picker up to 240 pt wide does not fit a 160 pt window. Both hosts
/// draw this and bring their own controls, which is also what keeps the guarantee
/// readable — there is one renderer, mounted in one place at a time.
struct ViewportContent: View {
    let model: ViewportModel
    /// `nil` where this host offers no teleop at all — over the relay, and in the
    /// floating window, where the robot is watched rather than driven.
    ///
    /// It reaches **both** renderers, but not on the same terms: the camera takes
    /// it from every host that has one, while the scene takes it only from a
    /// source that drives its own model (`ViewportModel.offersSceneTeleop`). The
    /// gate is here and not at the call sites because one factory feeds both
    /// branches — withholding it up there would take the camera's joystick away
    /// from a LAN robot along with the scene's.
    var makeTeleop: TeleopFactory?
    /// Travels beside `makeTeleop` and is `nil` in the same places: only the host that
    /// offers a joystick has anything to hand the head over from.
    var standDown: TeleopStandDown?
    /// The robot behind the picture, for the stopped camera's caption: whether an app
    /// took the robot's media, and which app. Both hosts have one; a preview may not.
    var robot: RobotSession?

    var body: some View {
        if let setupError = model.setupError {
            ContentUnavailableView(
                .reachy("Viewport unavailable"),
                systemImage: "exclamationmark.triangle",
                description: Text(setupError)
            )
        } else {
            switch model.content {
            case .scene:
                if let sceneModel = model.sceneModel {
                    SceneViewport(
                        model: sceneModel,
                        makeTeleop: model.offersSceneTeleop ? makeTeleop : nil,
                        standDown: model.offersSceneTeleop ? standDown : nil
                    )
                } else {
                    ViewportStatus.loading("Connecting…", progress: nil)
                }
            case .camera:
                if let session = model.cameraSession {
                    CameraViewport(session: session, makeTeleop: makeTeleop, standDown: standDown, robot: robot)
                } else {
                    ViewportStatus.loading("Connecting…", progress: nil)
                }
            }
        }
    }
}

/// The pad, and beside it the way back from where the pad can leave you.
///
/// One cluster for two renderers. It floats over the picture rather than sitting
/// in `ViewportView`'s control cluster: that one is built a level up and does not
/// own this driver, and here the pad lands under the thumb that just turned the
/// robot. Each host decides *whether* to mount it — see `CameraViewport` and
/// `SceneViewport` — and this type decides what it looks like once mounted.
///
/// **An overlay, and it used to be a bottom `safeAreaInset`.** An inset is
/// subtracted from the renderer's rectangle, and this one costs a fixed
/// 140 + 2 × 16 = 172 pt of *height* — nothing on a portrait iPhone's 874, two
/// thirds of a landscape one's 402. With the navigation and tab bars taking
/// their own share, the camera was left ~86 pt to letterbox 16:9 into and
/// rendered a 145 × 80 pt picture in the middle of an 874 pt screen. Nothing
/// moves by drawing it over instead: the pad's own rectangle is
/// `bottom − 156 … bottom − 16` either way.
///
/// It is the same symptom `CameraVideoView`'s doc comment describes and a
/// different cause; that one was the renderer's intrinsic size, and it is fixed.
/// Measure the rectangle the picture is handed before reaching for it.
struct TeleopPadCluster: View {
    let isVisible: Bool
    let makeTeleop: TeleopFactory
    /// Called on the pad's first deflection, so the robot's own head behaviours let
    /// go before this one starts driving. `nil` leaves them alone, which is what a
    /// preview and the floating window both want.
    var standDown: TeleopStandDown?
    /// `nil` is the shared hub, resolved below as the Controller screen resolves it; a
    /// preview hands in one in the state it shows.
    var headphones: HeadphoneTeleop?

    @State private var driver: TeleopDriver
    /// Read nothing on construction, so a default is safe here (`AGENTS.md`, TN3211).
    @State private var ownership = TeleopOwnership()
    @Environment(\.reachyPreviewMode) private var previewMode
    @Environment(\.headTrackingMayDrive) private var headTrackingMayDrive
    /// The robot behind the picture, from `ViewportView`. Nil in a preview that hands
    /// in none, and then the pad drives as it always did.
    @Environment(\.teleopSession) private var session

    init(
        isVisible: Bool,
        makeTeleop: @escaping TeleopFactory,
        standDown: TeleopStandDown? = nil,
        driver: TeleopDriver = TeleopDriver(),
        headphones: HeadphoneTeleop? = nil
    ) {
        self.isVisible = isVisible
        self.makeTeleop = makeTeleop
        self.standDown = standDown
        self.headphones = headphones
        _driver = State(initialValue: driver)
    }

    private var headphonesHub: HeadphoneTeleop? {
        headphones ?? (previewMode ? nil : .shared)
    }

    /// Why the pad stands down, or nil while a touch may drive. An app that holds the
    /// robot is named only after a Cancel: until then a touch is what asks.
    private var standDownCaption: String? {
        session.flatMap { ownership.caption($0, namesUndecidedApp: false) }
    }

    /// What the game controller and the headphones follow: they take the robot from
    /// nobody, so an app that holds it keeps it until a touch has asked.
    private var drivesFreely: Bool {
        session.map(TeleopOwnership.drivesFreely) ?? true
    }

    var body: some View {
        ZStack {
            if isVisible {
                // A stack of one while the pad may drive, so a capture without the
                // caption lays the pad out exactly as before it existed.
                VStack(alignment: .trailing, spacing: Space.sm) {
                    if let standDownCaption {
                        standDownLabel(standDownCaption)
                    }
                    HStack(spacing: Space.md) {
                        // Each button is a conditional child of its own, so a capture with
                        // neither lays the pad out exactly as before they existed.
                        headTrackingButton
                        recenterButton
                        JoystickPad(mapping: driver.mapping) { deflection in
                            // With an app on the robot the first touch asks, and moves
                            // nothing until the reader has answered.
                            guard ownership.mayDrive(session) else { return }
                            driver.apply(deflection)
                            standDown?()
                        }
                        .frame(width: 140, height: 140)
                        // Two writers on one target fight every frame, and a move or a
                        // power change has the head already.
                        .disabled(headphonesHub?.drives(driver) == true || standDownCaption != nil)
                        // On the same chrome as the buttons beside it: over a camera
                        // frame the pad's own quaternary fill was invisible, and a knob
                        // floating over the picture read as a stray dot.
                        .padding(Space.sm)
                        .reachySurface(.chrome, in: .circle)
                    }
                }
                // On the pad and not on the cluster: a pad hidden under a picture that
                // does not stream would hold its visit, and no parking could follow.
                .onAppear { connectTeleop() }
                // Hands the visit back, which parks the robot once no other surface drives it.
                .onDisappear { driver.stop() }
                .padding()
                .animation(Motion.stateChange, value: driver.isBodyTurned)
                .animation(Motion.stateChange, value: standDownCaption)
            }
        }
        // Below the Controller screen when both are on screen — an iPad under a
        // sidebar shows the two at once — so a controller never drives two drivers.
        .gamepadTeleop(driver, priority: .overlay, standDown: standDown, isActive: isVisible && drivesFreely)
        // The same order for a head: the Controller screen outranks this pad, and leaving
        // it hands the head here, so a reader can follow with their head and watch the
        // picture at once.
        .headphoneTeleop(
            driver,
            priority: .overlay,
            isActive: isVisible && headTrackingMayDrive && drivesFreely,
            hub: headphones
        )
        // A move, a wake or an app left the head somewhere else.
        .onChange(of: drivesFreely) { _, drives in
            if drives {
                Task { await driver.readopt() }
            } else {
                driver.hold()
            }
        }
        .teleopTakeOverDialog(ownership, session: session)
    }

    /// One short line over the pad, on the chrome the buttons sit on, so it reads over
    /// any picture. A rounded rectangle rather than the hearing badge's capsule, because
    /// a power sentence wraps on a portrait phone.
    private func standDownLabel(_ caption: String) -> some View {
        Text(caption)
            .font(Typography.status)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.trailing)
            .padding(.horizontal, Space.md)
            .padding(.vertical, Space.sm)
            .reachySurface(.chrome, in: Radius.rect(Radius.md))
            .transition(.opacity)
    }

    /// Offered only once the body is actually turned — at neutral there is nothing
    /// to return from, and neither renderer has another readout of where the robot
    /// is facing, so the button appearing *is* the notice that it has been left off
    /// centre.
    ///
    /// The return is smooth without anything here doing so: `reset()` moves a
    /// goal, and both transports walk their emitted pose toward it under
    /// `TargetSlewLimiter`. Easing it a second time on this side would fight the
    /// pacer that already does it.
    @ViewBuilder
    private var recenterButton: some View {
        if driver.isBodyTurned {
            Button {
                guard ownership.mayDrive(session) else { return }
                driver.reset()
            } label: {
                Label(.reachy("Reset to neutral"), systemImage: "arrow.counterclockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(ViewportControlButtonStyle())
            .help(Text(.reachy("Reset to neutral")))
            .disabled(standDownCaption != nil)
            .transition(.scale.combined(with: .opacity))
        }
    }

    /// "Follow my head" over the picture, where a followed head is worth the most.
    /// Absent where the device cannot read headphones, and after a refusal: the
    /// Controller screen's section says why and opens Settings, which a glyph cannot.
    @ViewBuilder
    private var headTrackingButton: some View {
        if let hub = headphonesHub, hub.status != .unsupported, hub.status != .denied {
            Button {
                hub.setOn(!hub.isOn)
            } label: {
                Label(.reachy("Follow my head"), systemImage: Self.headTrackingSymbol)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(hub.isOn ? Tone.brand.style : Tone.quiet.style)
            }
            .buttonStyle(ViewportControlButtonStyle())
            .help(Text(.reachy("Follow my head")))
            .accessibilityValue(Text(hub.isOn ? .reachy("On") : .reachy("Off")))
        }
    }

    /// The device that reads the head: headphones, or on visionOS the headset itself.
    private static var headTrackingSymbol: String {
        #if os(visionOS)
            "visionpro"
        #else
            "airpods.pro"
        #endif
    }

    /// With the robot's session the driver starts from the robot's own pose and holds a
    /// visit, so leaving parks the robot; without one it starts as it always did.
    private func connectTeleop() {
        guard !previewMode else { return }
        if let session {
            try? driver.start(makeTeleop, session: session)
        } else {
            try? driver.start(makeTeleop)
        }
    }
}

/// What the viewport can be switched between here. Shared, because the tab draws
/// a segmented picker over it and the floating window two icons, and a control
/// that appears in one and not the other would be a fork nobody asked for.
enum ViewportOptions {
    @MainActor
    static func offered(by model: ViewportModel, offersCamera: Bool) -> [ViewportModel.Content] {
        (model.offersScene ? [.scene] : []) + (offersCamera ? [.camera] : [])
    }
}

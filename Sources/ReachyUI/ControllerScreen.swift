import ReachyDesign
import ReachyKit
import ReachyTeleop
import SwiftUI

/// Live teleop: joystick drives head yaw/pitch and turns the body when held
/// sideways, sliders do the rest.
/// Targets stream over `ws/set_target`; the daemon clamps safety limits.
struct ControllerScreen: View {
    let session: RobotSession
    /// The same closure `CameraViewport` gets, built from the one `PresenceModel` in
    /// `LiveTab`: this pad drives the same head, so it owes the same hand-off, and a
    /// second model here would let one joystick turn a behaviour off behind a switch
    /// still showing it on.
    var standDown: TeleopStandDown?
    /// `nil` is the shared one, resolved in the body for the reason the hub's own
    /// modifier gives; a preview hands in one naming a controller nobody connected.
    var gamepad: GamepadTeleop?

    @State private var driver: TeleopDriver
    @State private var setupError: String?
    @State private var recorder: MoveRecorderModel
    /// Reads nothing on construction, so a default is safe here (`AGENTS.md`, TN3211).
    @State private var ownership = TeleopOwnership()
    /// `nil` is the shared hub, resolved in the body as `gamepad` is; a preview hands in
    /// one in the state it shows.
    var headTracking: HeadphoneTeleop?
    @Environment(\.reachyPreviewMode) private var previewMode

    init(
        session: RobotSession,
        standDown: TeleopStandDown? = nil,
        gamepad: GamepadTeleop? = nil,
        driver: TeleopDriver = TeleopDriver(),
        setupError: String? = nil,
        recorder: MoveRecorderModel? = nil,
        headTracking: HeadphoneTeleop? = nil
    ) {
        self.session = session
        self.standDown = standDown
        self.gamepad = gamepad
        _driver = State(initialValue: driver)
        _setupError = State(initialValue: setupError)
        _recorder = State(initialValue: recorder ?? MoveRecorderModel())
        self.headTracking = headTracking
    }

    /// When this screen drives: awake, no move and no power change under way
    /// (`RobotSession.teleopHold`), and no app holding the robot. A stream of targets
    /// just after the motors come on can take the daemon down
    /// (pollen-robotics/reachy_mini#1430), and the daemon ignores targets during a move,
    /// so every control, the game controller and the headphones follow this one gate.
    private var drivesFreely: Bool {
        TeleopOwnership.drivesFreely(session)
    }

    /// The injected hub, else the shared one — never in a capture, which must not read
    /// the headphones of the machine rendering it.
    private var headTrackingHub: HeadphoneTeleop? {
        headTracking ?? (previewMode ? nil : .shared)
    }

    /// The pad and the roll slider go out while a head steers this screen's target:
    /// two writers on one target fight every frame.
    private var headIsFollowed: Bool {
        headTrackingHub?.drives(driver) == true
    }

    /// The injected hub, else the shared one — except in a capture, which must not
    /// depend on whatever controller is paired to the machine rendering it.
    private var gamepadHub: GamepadTeleop? {
        gamepad ?? (previewMode ? nil : .shared)
    }

    /// How often a take samples the driver.
    ///
    /// 10 Hz because that is the daemon's own full-state rate and well inside what
    /// `ws/set_target` accepts — a take is replayed as targets, so sampling faster
    /// buys resolution the robot's own loop would smooth away anyway.
    private static let sampleInterval = Duration.milliseconds(100)

    // Comfortable UI ranges; hardware limits (clamped by the daemon anyway):
    // head pitch/roll ±40°, yaw ±180°. Body yaw is `TeleopDriver.bodyYawLimit`, which
    // is the URDF's own ±160° rather than a comfortable range — past it the daemon
    // truncates, and the head's world yaw is computed from the number this slider set.
    // Height and antennas are `TeleopDriver`'s too, because a game controller's held
    // buttons integrate inside the same ranges these sliders offer.

    var body: some View {
        @Bindable var driver = driver
        Form {
            if !session.isAwake {
                Section {
                    AsleepBanner(session: session)
                }
            }
            // Above the pad, not under the sliders: a failed setup leaves every control
            // below inert, and the one line saying why used to sit past the fold — the
            // `Controller — setup failed` reference showed a healthy screen for as long
            // as the row was at the bottom.
            if let setupError {
                Section {
                    ReachyErrorRow(setupError, retry: start)
                }
            }
            // Above the pad for the reason the setup error is: it says why every control
            // below is inert. The asleep banner already speaks for a sleeping robot.
            if session.isAwake, let caption = ownership.caption(session, namesUndecidedApp: true) {
                standDownSection(caption)
            }
            Group {
                Section {
                    JoystickPad(mapping: driver.mapping) { deflection in
                        driver.apply(deflection)
                        standDown?()
                    }
                    .frame(maxWidth: 280)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.sm)
                    // A thumb and a head on one target would fight every frame.
                    .disabled(headIsFollowed)
                } header: {
                    Text(.reachy("Head"))
                } footer: {
                    // A sentence where a header carried "yaw / pitch": the words
                    // are the robot's, and the reader's are "look" and "turn".
                    Text(.reachy("Drag to look around. Hold at the side to turn the body."))
                }
                if let headTrackingHub {
                    HeadTrackingSection(model: headTrackingHub)
                }
                if let controllerName = gamepadHub?.controllerName {
                    GamepadLegendSection(controllerName: controllerName)
                }
                recordingSection
                Section(.reachy("Roll and height")) {
                    slider(
                        .reachy("Roll"),
                        value: $driver.roll,
                        range: -driver.mapping.headAngle ... driver.mapping.headAngle,
                        format: .degrees
                    )
                    .disabled(headIsFollowed)
                    slider(
                        .reachy("Height"),
                        value: $driver.z,
                        range: -TeleopDriver.heightLimit ... TeleopDriver.heightLimit,
                        format: .millimeters
                    )
                }
                Section(.reachy("Body")) {
                    slider(
                        .reachy("Body yaw"),
                        value: $driver.bodyYaw,
                        range: -TeleopDriver.bodyYawLimit ... TeleopDriver.bodyYawLimit,
                        format: .degrees
                    )
                }
                Section(.reachy("Antennas")) {
                    slider(
                        .reachy("Left"),
                        value: $driver.antennaLeft,
                        range: -TeleopDriver.antennaLimit ... TeleopDriver.antennaLimit,
                        format: .degrees
                    )
                    slider(
                        .reachy("Right"),
                        value: $driver.antennaRight,
                        range: -TeleopDriver.antennaLimit ... TeleopDriver.antennaLimit,
                        format: .degrees
                    )
                }
                Section {
                    Button(.reachy("Reset to neutral")) { driver.reset() }
                }
            }
            .disabled(!drivesFreely)
        }
        .formStyle(.grouped)
        .navigationTitle(.reachy("Controller"))
        // A game controller and a followed head drive without a touch on the screen.
        .keepsScreenAwake(session.isAwake)
        // The controller drives this pad exactly when a thumb could: the controls
        // below are disabled while the robot sleeps or stands down, and so is the controller.
        .gamepadTeleop(driver, priority: .screen, standDown: standDown, isActive: drivesFreely, hub: gamepad)
        .onAppear {
            start()
            // Opening the screen over an app that holds the robot asks at once.
            if !previewMode {
                ownership.ask(session)
            }
        }
        // Above the pad over the camera when both are on screen, the same order the game
        // controller keeps. Leaving the screen gives the head to that pad, still on.
        .headphoneTeleop(driver, priority: .screen, isActive: drivesFreely, hub: headTracking)
        .teleopTakeOverDialog(ownership, session: session)
        // A take starts and ends under a thumb that is on the pad rather than on the
        // button, so the moment is felt rather than watched.
        .sensoryFeedback(trigger: recorder.isRecording) { _, isRecording in
            isRecording ? .start : .stop
        }
        // A wake, a move, a parking or an app left the head somewhere else, so the
        // screen starts again from where it is (neutral when that cannot be read).
        .onChange(of: drivesFreely) { _, drives in
            if drives {
                Task { await driver.readopt() }
            } else {
                driver.hold()
                // The stand-down disables Stop recording too, and the sampler would go on
                // adding frames of a head nobody drives. So the take ends here, as on
                // leaving the screen, and not in a preview, for the same reason.
                if !previewMode {
                    recorder.endRecording(named: Self.defaultName(for: recorder.recordings.count))
                }
            }
        }
        .onDisappear {
            // A take that outlived the screen has nothing sampling it, so it would
            // save whatever it happened to hold — end it here rather than keep a
            // stopwatch running over a driver nobody is driving. Not in a preview:
            // the stencil captures one model four times, and ending the seeded take
            // after the first capture emptied the other three.
            if !previewMode {
                recorder.endRecording(named: Self.defaultName(for: recorder.recordings.count))
            }
            // Hands the visit back, which parks the robot once no other surface drives it.
            driver.stop()
        }
    }

    /// Why the controls are off, and the way back to them when an app holds the robot.
    private func standDownSection(_ caption: String) -> some View {
        Section {
            Text(caption)
                .foregroundStyle(.secondary)
            if session.teleopMayDrive, !ownership.isTakingOver, TeleopOwnership.app(holding: session) != nil {
                Button(.reachy("Stop the app")) { ownership.ask(session) }
            }
        }
    }

    /// Recording is here rather than on the Live tab because this is the screen that
    /// drives the robot: what a take captures is the target this screen is setting,
    /// and a button somewhere else would record a joystick the reader cannot see.
    ///
    /// The sampler is a `.task` keyed on `isRecording` — it exists exactly while a
    /// take does, and cancelling it is what stops it. It reads `driver.target`, which
    /// is the same value the channel is being sent, so a take is what the robot was
    /// asked to do rather than a second guess at it.
    private var recordingSection: some View {
        Section {
            Button {
                toggleRecording()
            } label: {
                Label(
                    recorder.isRecording ? .reachy("Stop recording") : .reachy("Record a move"),
                    systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle"
                )
            }
            .tint(recorder.isRecording ? .red : nil)
            if recorder.isRecording {
                LabeledContent(.reachy("Recording")) {
                    Text(.reachy("\(recorder.elapsed.formatted(.number.precision(.fractionLength(1)))) s"))
                        .font(Typography.consoleLine)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text(.reachy("Takes are kept on this phone and play back from the Moves tab."))
        }
        .task(id: recorder.isRecording) {
            guard !previewMode, recorder.isRecording else { return }
            while !Task.isCancelled, recorder.isRecording {
                try? await Task.sleep(for: Self.sampleInterval)
                guard !Task.isCancelled else { return }
                recorder.capture(driver.target)
            }
        }
    }

    private func toggleRecording() {
        if recorder.isRecording {
            recorder.endRecording(named: Self.defaultName(for: recorder.recordings.count))
        } else {
            recorder.beginRecording()
        }
    }

    /// Named rather than prompted: the recording is the thing worth keeping, and a
    /// text field between the reader and the save is where a take gets lost. Renaming
    /// is a swipe away in the Moves tab.
    private static func defaultName(for existing: Int) -> String {
        String(localized: .reachy("Take \(existing + 1)"))
    }

    private enum SliderFormat { case degrees, millimeters }

    private func slider(
        _ title: LocalizedStringResource,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: SliderFormat
    ) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            HStack {
                Text(title)
                Spacer()
                Text(formatted(value.wrappedValue, as: format))
                    .font(Typography.consoleLine)
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .accessibilityLabel(Text(title))
        }
    }

    private func formatted(_ value: Double, as format: SliderFormat) -> String {
        switch format {
        case .degrees: String(format: "%.0f°", value * 180 / .pi)
        case .millimeters: String(format: "%.0f mm", value * 1000)
        }
    }

    private func start() {
        guard !previewMode else { return }
        do {
            try driver.start({ try session.makeTeleop() }, session: session)
        } catch {
            setupError = RobotSession.describe(error)
        }
    }
}

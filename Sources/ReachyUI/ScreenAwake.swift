import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// Keeps the display on while somebody watches or drives the robot.
///
/// A conversation, a camera picture and a software update are each on screen for longer
/// than the idle timer waits, and none of them asks for a touch. Without this the display
/// dims in the middle of the thing the reader is looking at.
///
/// One hub for the app, in `HeadphoneTeleop`'s shape: a surface claims the display and
/// releases it, and the system setting follows the first claim and the last release.
/// The setting is a process global, so two surfaces that each wrote it would have the
/// second one's disappearance switch off the first one's claim.
@MainActor
final class ScreenAwake {
    /// Stands in for the system setting. A test counts the switches through it.
    typealias Effect = @MainActor (Bool) -> Void

    /// The hub every surface claims. Only a host outside `reachyPreviewMode` reaches it,
    /// so no capture changes the setting of the simulator it runs on.
    static let shared = ScreenAwake()

    private var claims: Set<UUID> = []
    private let effect: Effect?
    #if os(macOS)
        private var activity: (any NSObjectProtocol)?
    #endif

    /// `nil` writes the system setting.
    init(effect: Effect? = nil) {
        self.effect = effect
    }

    var isHeld: Bool {
        !claims.isEmpty
    }

    func claim() -> UUID {
        let id = UUID()
        claims.insert(id)
        if claims.count == 1 {
            apply(true)
        }
        return id
    }

    /// A claim that is already gone changes nothing, so a release may arrive twice.
    func release(_ id: UUID) {
        guard claims.remove(id) != nil, claims.isEmpty else { return }
        apply(false)
    }

    private func apply(_ isOn: Bool) {
        if let effect {
            effect(isOn)
            return
        }
        #if os(macOS)
            // macOS has no idle timer to disable. An activity that needs the display is
            // the documented equivalent, and ending it gives the display back.
            if isOn {
                activity = ProcessInfo.processInfo.beginActivity(
                    options: .idleDisplaySleepDisabled,
                    reason: "The robot is in use"
                )
            } else if let activity {
                ProcessInfo.processInfo.endActivity(activity)
                self.activity = nil
            }
        #else
            UIApplication.shared.isIdleTimerDisabled = isOn
        #endif
    }
}

extension View {
    /// Holds the display on while `isActive` is true and this scene is in front.
    func keepsScreenAwake(_ isActive: Bool = true, hub: ScreenAwake? = nil) -> some View {
        modifier(ScreenAwakeClaim(isActive: isActive, hub: hub))
    }
}

/// `HeadphoneClaim`'s shape, for `HeadphoneClaim`'s reasons.
struct ScreenAwakeClaim: ViewModifier {
    let isActive: Bool
    /// Resolved here rather than defaulted at the call, because a main-actor default
    /// fails the `Apps/` build (`ReachyUI/AGENTS.md`).
    let hub: ScreenAwake?
    @Environment(\.reachyPreviewMode) private var previewMode
    @Environment(\.scenePhase) private var scenePhase

    /// A scene that left the front holds nothing: the system ignores the setting of an
    /// app in the background, and a claim kept there would come back with the app and
    /// hold the display for a screen nobody opened again.
    static func holds(isActive: Bool, scenePhase: ScenePhase, previewMode: Bool) -> Bool {
        isActive && scenePhase == .active && !previewMode
    }

    private var holdsClaim: Bool {
        Self.holds(isActive: isActive, scenePhase: scenePhase, previewMode: previewMode)
    }

    func body(content: Content) -> some View {
        content.task(id: holdsClaim) {
            guard holdsClaim else { return }
            let hub = hub ?? .shared
            let id = hub.claim()
            // The claim lives exactly as long as this task: the view leaving, `isActive`
            // turning false or the scene leaving the front cancels it.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
            }
            hub.release(id)
        }
    }
}

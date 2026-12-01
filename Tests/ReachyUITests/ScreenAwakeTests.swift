import Foundation
@testable import ReachyUI
import SwiftUI
import Testing

/// The hub's arithmetic and the modifier's gate. Whether the display really stays on is
/// a device check: the setting belongs to the system and nothing here can read it back.
@MainActor
@Suite("Screen awake")
struct ScreenAwakeTests {
    /// The switches the hub asked for, in order.
    private final class Switches {
        var values: [Bool] = []
    }

    private func makeHub() -> (ScreenAwake, Switches) {
        let switches = Switches()
        return (ScreenAwake { switches.values.append($0) }, switches)
    }

    @Test("the first claim switches the display on, and only the first")
    func firstClaimSwitchesOn() {
        let (hub, switches) = makeHub()

        _ = hub.claim()
        _ = hub.claim()

        #expect(switches.values == [true])
        #expect(hub.isHeld)
    }

    @Test("the display is given back with the last release, not with the first")
    func lastReleaseSwitchesOff() {
        let (hub, switches) = makeHub()
        let conversation = hub.claim()
        let camera = hub.claim()

        hub.release(conversation)
        #expect(switches.values == [true])
        #expect(hub.isHeld)

        hub.release(camera)
        #expect(switches.values == [true, false])
        #expect(!hub.isHeld)
    }

    @Test("a release that arrives twice does not give back another surface's claim")
    func doubleReleaseChangesNothing() {
        let (hub, switches) = makeHub()
        let leaving = hub.claim()
        _ = hub.claim()

        hub.release(leaving)
        hub.release(leaving)

        #expect(switches.values == [true])
        #expect(hub.isHeld)
    }

    @Test("a release nobody claimed switches nothing")
    func unknownReleaseChangesNothing() {
        let (hub, switches) = makeHub()

        hub.release(UUID())

        #expect(switches.values.isEmpty)
    }

    @Test("a claim after the last release switches the display on again")
    func claimsAgainAfterRelease() {
        let (hub, switches) = makeHub()

        hub.release(hub.claim())
        _ = hub.claim()

        #expect(switches.values == [true, false, true])
    }

    @Test("a surface holds the display only in front, when active and outside a capture")
    func modifierGate() {
        #expect(ScreenAwakeClaim.holds(isActive: true, scenePhase: .active, previewMode: false))
        #expect(!ScreenAwakeClaim.holds(isActive: false, scenePhase: .active, previewMode: false))
        #expect(!ScreenAwakeClaim.holds(isActive: true, scenePhase: .inactive, previewMode: false))
        #expect(!ScreenAwakeClaim.holds(isActive: true, scenePhase: .background, previewMode: false))
        #expect(!ScreenAwakeClaim.holds(isActive: true, scenePhase: .active, previewMode: true))
    }
}

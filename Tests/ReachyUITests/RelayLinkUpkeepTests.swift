@testable import ReachyMedia
@testable import ReachyUI
import SwiftUI
import Testing

/// What the root owes a relay session at the edges of the app's life: a check when it
/// comes back from the background, and a hang-up when it ends. Driven through the two
/// seams, so no robot and no relay are needed; the links are inert previews.
@MainActor
@Suite("Relay link upkeep")
struct RelayLinkUpkeepTests {
    private final class Calls {
        var confirmed: [ObjectIdentifier] = []
        var hungUp: [ObjectIdentifier] = []
    }

    private func upkeep(_ calls: Calls) -> RelayLinkUpkeep {
        RelayLinkUpkeep(
            confirm: { calls.confirmed.append(ObjectIdentifier($0)) },
            hangUp: { calls.hungUp.append(ObjectIdentifier($0)) }
        )
    }

    private func leaveAndComeBack(
        _ upkeep: RelayLinkUpkeep,
        leaving: RemoteRobotLink?,
        returning: RemoteRobotLink?
    ) async {
        await upkeep.sceneChanged(to: .inactive, link: leaving)
        await upkeep.sceneChanged(to: .background, link: leaving)
        await upkeep.sceneChanged(to: .inactive, link: returning)
        await upkeep.sceneChanged(to: .active, link: returning)
    }

    @Test("a link that streamed when the app left is checked once when it comes back")
    func checksALinkLeftStreaming() async {
        let calls = Calls()
        let upkeep = upkeep(calls)
        let link = RemoteRobotLink.preview(camera: .preview(.streaming))

        await leaveAndComeBack(upkeep, leaving: link, returning: link)
        #expect(calls.confirmed == [ObjectIdentifier(link)])

        // One check per trip to the background.
        await upkeep.sceneChanged(to: .inactive, link: link)
        await upkeep.sceneChanged(to: .active, link: link)
        #expect(calls.confirmed.count == 1)
    }

    /// Control Centre pulled down, or a system prompt: the app kept running, so the link
    /// had no time to die unnoticed.
    @Test("a trip that never reached the background checks nothing")
    func inactiveIsNotAway() async {
        let calls = Calls()
        let upkeep = upkeep(calls)
        let link = RemoteRobotLink.preview(camera: .preview(.streaming))

        await upkeep.sceneChanged(to: .inactive, link: link)
        await upkeep.sceneChanged(to: .active, link: link)

        #expect(calls.confirmed.isEmpty)
    }

    @Test("a session that already noticed, or one that was not streaming, is not checked")
    func onlyAStreamThatStillStreams() async {
        let calls = Calls()
        let upkeep = upkeep(calls)

        // Streamed when the app left, and heals itself by the time it comes back.
        let healing = RemoteRobotLink.preview(camera: .preview(.streaming))
        await upkeep.sceneChanged(to: .background, link: healing)
        healing.camera.phase = .connecting
        await upkeep.sceneChanged(to: .active, link: healing)

        // Not streaming when the app left; it connected while the app was away.
        let fresh = RemoteRobotLink.preview(camera: .preview(.stalled))
        await upkeep.sceneChanged(to: .background, link: fresh)
        fresh.camera.phase = .streaming
        await upkeep.sceneChanged(to: .active, link: fresh)

        #expect(calls.confirmed.isEmpty)
    }

    @Test("a link dialled while the app was away is not the one to check")
    func aDifferentLinkIsNotChecked() async {
        let calls = Calls()
        let upkeep = upkeep(calls)
        let left = RemoteRobotLink.preview(camera: .preview(.streaming))
        let dialled = RemoteRobotLink.preview(camera: .preview(.streaming))

        await leaveAndComeBack(upkeep, leaving: left, returning: dialled)

        #expect(calls.confirmed.isEmpty)
    }

    /// The root holds a link only over the relay, so the LAN arrives here as none.
    @Test("with no relay link there is nothing to check or hang up")
    func noLinkNoEffect() async {
        let calls = Calls()
        let upkeep = upkeep(calls)

        await leaveAndComeBack(upkeep, leaving: nil, returning: nil)
        upkeep.appWillTerminate(link: nil)

        #expect(calls.confirmed.isEmpty)
        #expect(calls.hungUp.isEmpty)
    }

    @Test("termination hangs up the relay link")
    func terminationHangsUp() {
        let calls = Calls()
        let upkeep = upkeep(calls)
        let link = RemoteRobotLink.preview(camera: .preview(.streaming))

        upkeep.appWillTerminate(link: link)

        #expect(calls.hungUp == [ObjectIdentifier(link)])
        #expect(calls.confirmed.isEmpty)
    }
}

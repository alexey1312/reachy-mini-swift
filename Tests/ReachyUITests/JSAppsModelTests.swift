import ReachyKit
@testable import ReachyUI
import Testing

/// The Web apps section: what it says is missing, and what its list holds.
@MainActor
@Suite("JS apps model", .timeLimit(.minutes(1)))
struct JSAppsModelTests {
    private func access(
        username: String? = "fan",
        hasHardwareID: Bool = true,
        robotAccount: HFAuthStatus? = HFAuthStatus(isLoggedIn: true, username: "fan"),
        relay: RelayStatus? = RelayStatus(state: .connected, isConnected: true)
    ) -> JSAppsAccess {
        JSAppsAccess(username: username, hasHardwareID: hasHardwareID, robotAccount: robotAccount, relay: relay)
    }

    @Test("with all three conditions met nothing is missing")
    func nothingMissing() {
        #expect(access() == JSAppsAccess())
        #expect(access().missing == nil)
    }

    /// The steps depend on each other, so one is offered at a time, in that order.
    @Test("the first missing condition is the one to fix")
    func order() {
        let offline = RelayStatus(state: .waitingForToken, isConnected: false)
        let unlinked = HFAuthStatus(isLoggedIn: false, username: nil)

        #expect(access(username: nil, robotAccount: unlinked, relay: offline).missing == .account)
        #expect(access(robotAccount: unlinked, relay: offline).missing == .robotLink)
        #expect(access(relay: offline).missing == .remoteAccess)
    }

    @Test("a robot linked to another account is not this reader's to open")
    func otherAccount() {
        let other = access(robotAccount: HFAuthStatus(isLoggedIn: true, username: "somebody-else"))

        #expect(other.robotLink == .otherAccount)
        #expect(other.missing == .robotLink)
    }

    /// A question the robot did not answer is not a "no".
    @Test("an unknown condition blocks nothing")
    func unknownBlocksNothing() {
        #expect(access(robotAccount: nil, relay: nil).missing == nil)
        #expect(JSAppsModel.preview(access: nil).canOpen)
    }

    /// Project rule 4: a robot is found on central by hardware id alone.
    @Test("a robot with no hardware id or no relay has nothing to fix")
    func nothingToFix() {
        #expect(access(hasHardwareID: false).missing == .nothingToDo)
        #expect(access(relay: RelayStatus(state: .unavailable, isConnected: false)).missing == .nothingToDo)
    }

    @Test("the store's search, scope and order apply to the web apps")
    func filters() {
        let model = JSAppsModel.preview()

        #expect(model.visibleApps(scope: .official) == [.previewTelepresence])
        #expect(model.visibleApps(scope: .community) == [.previewHelloWorld, .previewPuppet])
        #expect(model.visibleApps(search: "tfrere") == [.previewHelloWorld])
        #expect(model.visibleApps(sort: .name) == [.previewPuppet, .previewHelloWorld, .previewTelepresence])
        #expect(model.visibleApps(sort: .likes) == [.previewTelepresence, .previewHelloWorld, .previewPuppet])
        // The catalogue gives no dates, so a date order chosen in Discover keeps Pollen's.
        #expect(model.visibleApps(sort: .updated) == JSApp.previewCatalogue)
    }
}

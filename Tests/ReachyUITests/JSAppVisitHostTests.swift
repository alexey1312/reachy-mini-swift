import Foundation
import ReachyKit
@testable import ReachyUI
import Testing

/// The tasks that run the visit's effects, and the page they bring up. Which effect
/// follows which event is `JSAppVisitWalkTests`' half.
@MainActor
@Suite("JS app visit host", .timeLimit(.minutes(1)))
struct JSAppVisitHostTests {
    private static let app = JSApp(id: "tfrere/reachy-mini-sdkjs-demo-static", title: "Hello")
    private static let url = URL(string: "https://tfrere-reachy-mini-sdkjs-demo-static.static.hf.space/")!

    @MainActor
    private final class World {
        var calls: [String] = []
        var check = JSAppVisit.Check.free(isRelayed: true)
        var address: URL? = JSAppVisitHostTests.url
        /// Ends the clock that runs now. Nothing here waits for real time.
        var clock: CheckedContinuation<Void, Never>?

        var services: JSAppVisitHost.Services {
            JSAppVisitHost.Services(
                prepare: { [self] _ in calls.append("prepare"); return .done },
                check: { [self] in calls.append("check"); return check },
                stop: { [self] name in
                    calls.append("stop \(name ?? "-")")
                    check = .free(isRelayed: true)
                    return .done
                },
                lend: { [self] in calls.append("lend"); return true },
                takeBack: { [self] in calls.append("takeBack"); return true },
                address: { [self] _ in address },
                forgetSignIn: { [self] in calls.append("forget") },
                sleep: { [self] _ in await withCheckedContinuation { clock = $0 } }
            )
        }
    }

    private func settle(_ host: JSAppVisitHost, until holds: (JSAppVisitHost) -> Bool) async throws {
        for _ in 0 ..< 1000 where !holds(host) {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(holds(host), "stopped at \(host.state.phase)")
    }

    private func opened(_ world: World) async throws -> (JSAppVisitHost, JSAppPage) {
        let host = JSAppVisitHost(services: world.services)
        host.send(.open(Self.app))
        try await settle(host) { $0.page != nil }
        return try (host, #require(host.page))
    }

    @Test("over the relay the robot is lent, then the page opens, and a close brings it back")
    func wholeVisit() async throws {
        let world = World()
        let (host, page) = try await opened(world)
        #expect(world.calls == ["prepare", "check", "lend"])
        var scripts: [String] = []
        page.evaluate = { scripts.append($0) }

        page.receive(.appState(.init(phase: .connecting, step: .link)))
        page.receive(.appState(.init(phase: .live, daemonVersion: "1.16.0")))
        host.send(.close)
        #expect(scripts.count == 1)
        #expect(scripts.first?.contains("host:leaving") == true)
        #expect(host.page != nil)

        page.receive(.left)
        #expect(host.page == nil)
        try await settle(host) { $0.state.phase == .idle }
        #expect(world.calls == ["prepare", "check", "lend", "takeBack"])
        #expect(!host.isVisiting)
    }

    @Test("the reader's yes stops the app, and the robot is read again before the page opens")
    func stopThenOpen() async throws {
        let world = World()
        world.check = .running(.init(name: "chess", title: "Chess Coach"))
        let host = JSAppVisitHost(services: world.services)
        host.send(.open(Self.app))
        try await settle(host) { $0.state.phase == .asking(.init(name: "chess", title: "Chess Coach")) }
        #expect(host.isOpening)

        host.send(.stopRunningApp)
        try await settle(host) { $0.page != nil }

        #expect(world.calls == ["prepare", "check", "stop chess", "check", "lend"])
    }

    @Test("a page that says nothing in time goes, and the robot comes back before the failure shows")
    func openingDeadline() async throws {
        let world = World()
        let (host, _) = try await opened(world)
        try await settle(host) { _ in world.clock != nil }

        world.clock?.resume()

        try await settle(host) { $0.state.phase == .failed(.timedOut) }
        #expect(world.calls.last == "takeBack")
        #expect(host.page == nil)
    }

    @Test("a sign-in that ended before the page opened is a failure, not an empty page")
    func noAddress() async throws {
        let world = World()
        world.address = nil
        let host = JSAppVisitHost(services: world.services)
        host.send(.open(Self.app))

        try await settle(host) { host in
            if case .failed(.message) = host.state.phase { true } else { false }
        }
        #expect(host.page == nil)
    }

    @Test("signing out closes the page and forgets the narrow sign-in")
    func signOut() async throws {
        let world = World()
        let (host, _) = try await opened(world)

        host.send(.signedOut)

        #expect(host.page == nil)
        #expect(world.calls.contains("forget"))
        try await settle(host) { $0.state.phase == .idle }
    }

    @Test("each message of the protocol is one event of the visit, or none")
    func messages() {
        typealias Event = JSAppVisit.PageEvent
        #expect(Event(.ready) == nil)
        #expect(Event(.error(message: "a hiccup", fatal: false)) == nil)
        #expect(Event(.error(message: "HTTP 401", fatal: true)) == .failed("HTTP 401"))
        #expect(Event(.requestLeave) == .closeRequested)
        #expect(Event(.left) == .left)
        #expect(Event(.appState(.init(phase: .boot))) == .step(.load))
        #expect(Event(.appState(.init(phase: .connecting, step: nil))) == .step(.link))
        #expect(Event(.appState(.init(phase: .connecting, step: .session))) == .step(.session))
        #expect(Event(.appState(.init(phase: .connecting, step: .wake))) == .step(.wake))
        #expect(Event(.appState(.init(phase: .live))) == .step(.live))
        #expect(Event(.appState(.init(phase: .leaving))) == .leaving)
    }

    @Test("the steps on screen name the loan only when there is one")
    func steps() {
        func marks(_ phase: JSAppVisit.Phase, isLent: Bool) -> [JSAppVisitSteps.Mark] {
            JSAppVisitSteps(JSAppVisit.State(phase: phase, isLent: isLent)).rows.map(\.mark)
        }
        let session = JSAppVisit.Phase.open(.init(id: 1, step: .session))

        #expect(marks(.lending, isLent: true) == [.current, .waiting, .waiting, .waiting, .waiting])
        #expect(marks(session, isLent: true) == [.done, .done, .done, .current, .waiting])
        #expect(marks(session, isLent: false) == [.done, .done, .current, .waiting])
        #expect(marks(.leaving(page: 1, .closed), isLent: false) == [.current])
        #expect(marks(.returning(.closed), isLent: true) == [.done, .current])
    }
}

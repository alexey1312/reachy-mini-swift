import Foundation
import Observation
import ReachyDesign
import ReachyKit

/// Runs the effects of `JSAppVisit` and sends it the answers (ADR 0006, decision 3).
///
/// Every decision is in the reducer. What lives here is the work: which closure an
/// effect calls, and that one piece of work replaces the one before it. The ticket is
/// what makes a late answer harmless; the cancel only saves the network.
@MainActor
@Observable
final class JSAppVisitHost {
    /// What the visit needs from the rest of the app. Closures, so a test runs every
    /// effect with no session, no central and no web view.
    struct Services {
        /// The narrow sign-in and the robot on central.
        var prepare: @MainActor (JSApp) async -> JSAppVisit.Answer
        var check: @MainActor () async -> JSAppVisit.Check
        var stop: @MainActor (String?) async -> JSAppVisit.Answer
        /// Ends this app's relay session and answers whether central lists the robot free.
        var lend: @MainActor () async -> Bool
        /// Answers whether the session is connected again.
        var takeBack: @MainActor () async -> Bool
        /// The page's address with its credentials, or `nil` when the sign-in is gone.
        var address: @MainActor (JSApp) async -> URL?
        var forgetSignIn: @MainActor () -> Void
        var sleep: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    }

    private(set) var state = JSAppVisit.State()
    /// The page on screen. The web view mounts with it and is torn down with it.
    private(set) var page: JSAppPage?

    @ObservationIgnored private let services: Services
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?

    init(services: Services) {
        self.services = services
    }

    func send(_ event: JSAppVisit.Event) {
        let ticket = state.ticket
        // Only on a change: a page can report the same step many times a second.
        var next = state
        let effects = JSAppVisit.update(&next, event)
        if next != state {
            state = next
        }
        if ticket != state.ticket {
            work?.cancel()
            work = nil
        }
        effects.forEach(run)
    }

    /// An open is under way and the cover is not up yet: the app's row shows it.
    var isOpening: Bool {
        isVisiting && !state.isCovered
    }

    /// From the tap on Open to the robot being ours again.
    var isVisiting: Bool {
        switch state.phase {
        case .idle, .refused, .failed: false
        default: true
        }
    }

    private func run(_ effect: JSAppVisit.Effect) {
        let services = services
        switch effect {
        case let .prepare(app, ticket):
            start { await .prepared(ticket: ticket, services.prepare(app)) }
        case let .check(ticket):
            start { await .checked(ticket: ticket, services.check()) }
        case let .stop(name, ticket):
            start { await .stopped(ticket: ticket, services.stop(name)) }
        case let .lend(ticket):
            start { await .robotFree(ticket: ticket, services.lend()) }
        case let .takeBack(ticket):
            start { await .returned(ticket: ticket, services.takeBack()) }
        case let .startDeadline(deadline, ticket):
            start {
                try await services.sleep(deadline.duration)
                return .deadlinePassed(ticket: ticket)
            }
        case let .showPage(app, id):
            show(app, id: id)
        case .askPageToLeave:
            page?.askToLeave(within: JSAppVisit.Deadline.leaving.duration)
        case .dropPage:
            loading?.cancel()
            loading = nil
            page = nil
        case .forgetSignIn:
            services.forgetSignIn()
        }
    }

    /// An abandoned piece of work says nothing. A service that was cancelled and still
    /// answered is late, and the reducer knows it by the ticket.
    private func start(_ body: @escaping @MainActor () async throws -> JSAppVisit.Event) {
        work = Task { [weak self] in
            guard let event = try? await body() else { return }
            self?.send(event)
        }
    }

    private func show(_ app: JSApp, id: Int) {
        loading = Task { [weak self, services] in
            let url = await services.address(app)
            guard !Task.isCancelled, let self else { return }
            guard let url else {
                let reason = String(localized: .reachy("The Hugging Face sign-in for web apps ended."))
                send(.page(id: id, .died(reason)))
                return
            }
            page = JSAppPage(id: id, app: app, url: url) { [weak self] event in
                self?.send(.page(id: id, event))
            }
        }
    }
}

#if DEBUG
    extension JSAppVisitHost {
        /// Parked in one phase for a preview. Nothing is asked and no page loads.
        static func preview(
            _ phase: JSAppVisit.Phase = .idle,
            app: JSApp? = .previewHelloWorld,
            isLent: Bool = true
        ) -> JSAppVisitHost {
            let host = JSAppVisitHost(services: Services(
                prepare: { _ in .cancelled },
                check: { .cancelled },
                stop: { _ in .cancelled },
                lend: { false },
                takeBack: { false },
                address: { _ in nil },
                forgetSignIn: {}
            ))
            host.state.phase = phase
            host.state.app = phase == .idle ? nil : app
            host.state.isLent = isLent
            switch phase {
            case .lending, .open, .leaving, .returning, .failed: host.state.isCovered = true
            case .idle, .preparing, .checking, .asking, .stopping, .refused: break
            }
            return host
        }
    }
#endif

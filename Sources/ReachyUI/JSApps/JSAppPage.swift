import Foundation
import ReachyKit

/// One hosted page: where it is, and how messages go in and come out.
///
/// It decides nothing. What a message means for the visit is `JSAppVisit`'s, and
/// this translates protocol v1 into its events (ADR 0006).
@MainActor
final class JSAppPage {
    /// The ticket it was opened with, so that a late message names its page.
    let id: Int
    let app: JSApp
    let url: URL
    /// Runs a script in the page. Set by the web view once it exists.
    var evaluate: ((String) -> Void)?
    private let send: (JSAppVisit.PageEvent) -> Void

    init(id: Int, app: JSApp, url: URL, send: @escaping (JSAppVisit.PageEvent) -> Void) {
        self.id = id
        self.app = app
        self.url = url
        self.send = send
    }

    func receive(_ message: JSAppHostProtocol.PageMessage) {
        guard let event = JSAppVisit.PageEvent(message) else { return }
        send(event)
    }

    /// The page itself did not load, or its process ended.
    func died(_ message: String) {
        send(.died(message))
    }

    func askToLeave(within timeout: Duration) {
        guard let message = try? JSAppHostProtocol.leaving(reason: .userAction, timeout: timeout) else { return }
        evaluate?(JSAppHostBridge.post(message))
    }

    func themeChanged(_ theme: JSAppEmbed.Theme) {
        guard let message = try? JSAppHostProtocol.themeChanged(theme) else { return }
        evaluate?(JSAppHostBridge.post(message))
    }
}

extension JSAppVisit.PageEvent {
    /// `nil` for a message that changes nothing here: the SDK is ready, a debug line,
    /// or an error that the app survives.
    init?(_ message: JSAppHostProtocol.PageMessage) {
        switch message {
        case .ready, .other, .error(_, fatal: false):
            return nil
        case .requestLeave:
            self = .closeRequested
        case .left:
            self = .left
        case let .error(message, fatal: true):
            self = .failed(message)
        case let .appState(state):
            switch state.phase {
            case .boot: self = .step(.load)
            case .connecting: self = .step(Self.step(state.step))
            case .live: self = .step(.live)
            case .leaving: self = .leaving
            case .error: self = .failed(state.message ?? "")
            }
        }
    }

    /// The SDK can say `connecting` with no step. Reaching central is the first one.
    private static func step(_ step: JSAppHostProtocol.AppState.Step?) -> JSAppVisit.Step {
        switch step {
        case .link, nil: .link
        case .session: .session
        case .wake: .wake
        }
    }
}

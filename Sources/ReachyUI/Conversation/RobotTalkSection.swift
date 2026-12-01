import ReachyDesign
import ReachyKit
import SwiftUI

/// "Talk to Reachy" on the Robot tab: one tap to a conversation (`TalkModel`).
///
/// While the conversation app holds the robot the row opens the conversation at once.
/// Otherwise the button installs and starts the app, and the screen opens when the app
/// holds the robot. The caption under the button says each step, because the first
/// install is minutes long.
struct RobotTalkSection: View {
    let session: RobotSession
    @Bindable var talk: TalkModel
    @Bindable var conversation: ConversationModel

    var body: some View {
        Section {
            if let app = runningConversation {
                NavigationLink {
                    ConversationScreen(app: app, session: session, model: conversation)
                } label: {
                    Label(.reachy("Open the conversation"), systemImage: "bubble.left.and.bubble.right")
                }
            } else {
                Button {
                    Task { [attemptID = session.connectionAttemptID] in
                        await talk.talk(session: session, attemptID: attemptID)
                    }
                } label: {
                    Label(.reachy("Talk to Reachy"), systemImage: "bubble.left.and.bubble.right")
                }
                .disabled(talk.isWorking || session.powerTransition != nil)
                captionRow
            }
        } header: {
            Text(.reachy("Conversation"))
        } footer: {
            Text(
                .reachy(
                    "Reachy listens and answers through the conversation app on the robot. The first tap installs it."
                )
            )
        }
        .navigationDestination(isPresented: isReady) {
            if case let .ready(app) = talk.phase {
                ConversationScreen(app: app, session: session, model: conversation)
            }
        }
    }

    /// The conversation app holds the robot, read off the session's own reading.
    private var runningConversation: RobotApp? {
        guard case let .attach(app) = ConversationLaunch.plan(running: session.runningApp, isInstalled: nil) else {
            return nil
        }
        return app
    }

    @ViewBuilder
    private var captionRow: some View {
        if let text = Self.caption(for: talk.phase) {
            HStack(spacing: Space.sm) {
                if talk.isWorking {
                    ProgressView()
                }
                Text(text)
                    .foregroundStyle(isFailure ? Tone.warning.style : Tone.quiet.style)
            }
        }
    }

    private var isFailure: Bool {
        switch talk.phase {
        case .busy, .failed: true
        default: false
        }
    }

    private var isReady: Binding<Bool> {
        Binding(
            get: {
                if case .ready = talk.phase {
                    return true
                }
                return false
            },
            set: { isPresented in
                if !isPresented {
                    talk.reset()
                }
            }
        )
    }

    /// One sentence per step, so a caption can be checked without a view.
    static func caption(for phase: TalkModel.Phase) -> String? {
        switch phase {
        case .idle, .ready:
            nil
        case .checking:
            String(localized: .reachy("Checking the robot…"))
        case .clearing:
            String(localized: .reachy("Clearing an app that stopped…"))
        case .installing:
            String(localized: .reachy("Installing the conversation app. The first time takes a few minutes."))
        case .starting:
            String(localized: .reachy("Starting the conversation…"))
        case let .busy(app):
            String(localized: .reachy("“\(app.title)” holds the robot. Stop it, then try again."))
        case let .failed(message):
            message
        }
    }
}

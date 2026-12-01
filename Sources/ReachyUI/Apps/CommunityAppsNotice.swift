import ReachyDesign
import ReachyKit
import SwiftUI

/// What Discover says before it shows anybody's app for the first time.
///
/// App Review guideline 1.2 asks for an agreement before user-generated content is
/// shown, and Discover is exactly that: every Space tagged as a Reachy Mini app,
/// whoever wrote it — which, unlike a web page, then runs on the robot itself.
/// Versioned (`AppModerationStore.Notice`), so a notice that comes to say
/// something new is read again.
///
/// **An overlay over Discover rather than a sheet at launch.** Installed, the dock
/// and everything else in the app are the reader's own robot and owe nobody a
/// notice; and a reader who never opens Discover never meets a stranger's app.
///
/// **The web apps' notice is the same view with a second text** (ADR 0006,
/// decision 4). It says everything Discover's says, which is what lets one
/// agreement to it cover both lists, and it adds the Hugging Face sign-in a web
/// app receives. Only the `DEBUG` web apps' list shows it today.
struct CommunityAppsNotice: View {
    /// Which notice to show. Discover's unless a list asks for another.
    var notice: AppModerationStore.Notice = .communityApps
    let accept: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(.reachy("Apps from the community"), systemImage: "person.2")
        } description: {
            Text(description)
        } actions: {
            // The prominent action, because it is the one the notice asks for. As a
            // plain tinted button it read as a second link beside the policy link
            // under seven lines of text.
            ReachyActionButton(.reachy("Agree and continue"), action: accept)
            if let policy = URL(string: "https://huggingface.co/content-policy") {
                Link(destination: policy) {
                    Text(.reachy("Hugging Face content policy"))
                }
            }
        }
    }

    private var description: LocalizedStringResource {
        switch notice {
        case .communityApps:
            .reachy(
                // swiftlint:disable:next line_length
                "Apps in Discover are published on Hugging Face by their authors, not by this app, and run on your robot with its camera, microphone and motors. Objectionable apps are not welcome: report one from its page and Hugging Face reviews it, or hide its author's apps on this device."
            )
        case .webApps:
            .reachy(
                // swiftlint:disable:next line_length
                "Apps in Discover and web apps are published on Hugging Face by their authors, not by this app. They control your robot's camera, microphone and motors. A web app also receives a Hugging Face sign-in that gives your user name and profile, and that cannot change your account. Objectionable apps are not welcome. Report one from its page or its menu, and Hugging Face reviews it, or hide its author's apps on this device."
            )
        }
    }
}

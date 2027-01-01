import ReachyDesign
import ReachyKit
import SwiftUI

/// The page about one web app: what it is, what it gets, and who answers for it.
///
/// **Its Open is the consent for this app.** App Review guideline 4.7.3 asks for
/// consent before personal data goes to a piece of hosted software, "in each
/// instance", so an app's first open comes through here. Afterwards the row's own
/// Open goes straight to the app, for this account.
struct JSAppDetailSheet: View {
    let app: JSApp
    let model: JSAppsModel
    let open: () -> Void
    let dismiss: () -> Void

    var body: some View {
        Form {
            Section {
                AppIdentityHeader(app: app, primary: primary)
                if let summary = app.summary {
                    Text(verbatim: summary)
                }
            } footer: {
                if app.needsMoreThanSignIn {
                    Text(.reachy(
                        // swiftlint:disable:next line_length
                        "This app asks to change your Hugging Face repositories. Hey Reachy does not give that access to a web app. You can open it on Hugging Face."
                    ))
                } else if !model.canOpen {
                    Text(.reachy("Close this page and complete the step at the top of the web apps list."))
                } else {
                    Text(.reachy("Opens on this device. Reachy goes back to sleep when you close it."))
                }
            }

            if !app.needsMoreThanSignIn {
                access
            }

            Section {
                if let url = app.cardURL {
                    Link(destination: url) {
                        Label(.reachy("View on Hugging Face"), systemImage: "arrow.up.forward.square")
                    }
                }
                AppModerationActions(app: app, moderation: model.moderation, afterHiding: dismiss)
            } footer: {
                Text(.reachy("A report goes to Hugging Face, which moderates every Space."))
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(verbatim: app.title))
        #if os(iOS) || os(visionOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    ReachySheetDismissButton(action: dismiss)
                }
            }
    }

    private var primary: AppIdentityHeader.Primary? {
        guard !app.needsMoreThanSignIn else { return nil }
        return AppIdentityHeader.Primary(
            title: .reachy("Open"),
            systemImage: "play.fill",
            isEnabled: model.canOpen,
            action: open
        )
    }

    private var access: some View {
        Section {
            Label(.reachy("The robot's motors, camera, microphone and speaker"), systemImage: "gearshape.2")
            Label {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(.reachy("Hugging Face sign-in"))
                    Text(.reachy("Your user name and profile. It cannot change your account."))
                        .font(Typography.status)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "person.crop.circle")
            }
            LabeledContent {
                Text(.reachy("Asks first"))
            } label: {
                Label(.reachy("Microphone of this device"), systemImage: "mic")
            }
            LabeledContent {
                Text(.reachy("Never"))
            } label: {
                Label(.reachy("Camera of this device"), systemImage: "video.slash")
            }
        } header: {
            Text(.reachy("What this app gets"))
        } footer: {
            Text(.reachy("When you open this app, you agree to share this with its author."))
        }
    }
}

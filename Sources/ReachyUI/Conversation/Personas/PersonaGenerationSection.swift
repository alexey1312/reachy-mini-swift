import ReachyDesign
import ReachyKit
import SwiftUI

/// The top of a new personality: an idea, and Pollen's Space writes the rest.
///
/// Three states before anything is sent: signed out, which offers the sign-in;
/// not yet agreed, which says where the idea goes; and ready, which takes it.
/// Sections of the editor's `Form` rather than a screen of their own, so the fields
/// the Space fills are right under the idea that filled them.
struct PersonaGenerationSection: View {
    @Bindable var model: PersonaGenerationModel
    /// False where this host has no Hugging Face account to sign in to, such as a preview.
    let canSignIn: Bool
    let signIn: () -> Void
    let generate: () -> Void

    var body: some View {
        if !model.isSignedIn {
            signedOutSection
        } else if model.needsConsent {
            consentSection
        } else {
            ideaSection
            if model.avatar != .none {
                avatarSection
            }
        }
    }

    private var signedOutSection: some View {
        Section {
            Text(.reachy(
                // swiftlint:disable:next line_length
                "Sign in to Hugging Face, and Pollen's Space writes a personality from your idea and draws its avatar."
            ))
            .foregroundStyle(.secondary)
            if canSignIn {
                Button(.reachy("Sign in to Hugging Face"), action: signIn)
            }
        } header: {
            Text(.reachy("Generate"))
        }
    }

    private var consentSection: some View {
        Section {
            Text(.reachy(
                // swiftlint:disable:next line_length
                "Generate sends your idea and the names of the robot's voices to Reachy Sticker Generator, a Hugging Face Space that Pollen Robotics runs. The Space gives them to fal.ai, and an AI model from Google or OpenAI writes the personality."
            ))
            Text(.reachy(
                // swiftlint:disable:next line_length
                "The Space then draws the avatar with fal.ai from a few words about how the character looks. It puts each avatar and those words in a public gallery on Hugging Face. When the avatar is on this device, this app asks the Space to remove it from the gallery."
            ))
            Text(.reachy(
                // swiftlint:disable:next line_length
                "The avatar stays on this device, and the robot does not get it. This app sends no Hugging Face token to the Space."
            ))
            Link(destination: StickerSpaceClient.pageURL) {
                Text(.reachy("Pollen's Space on Hugging Face"))
            }
            Button(.reachy("Agree and continue")) {
                model.agree()
            }
        } header: {
            Text(.reachy("Generate"))
        }
    }

    private var ideaSection: some View {
        Section {
            TextField(.reachy("Describe Reachy in a sentence"), text: $model.idea, axis: .vertical)
                .lineLimit(2...)
            if model.writing == .writing {
                HStack(spacing: Space.sm) {
                    ProgressView()
                    Text(.reachy("Writing the personality…"))
                        .foregroundStyle(.secondary)
                }
            } else {
                Button(.reachy("Generate"), systemImage: "wand.and.sparkles", action: generate)
                    .disabled(!model.canGenerate)
            }
            if case let .failed(message) = model.writing {
                ReachyErrorRow(message)
            }
        } header: {
            Text(.reachy("Generate"))
        } footer: {
            Text(.reachy(
                // swiftlint:disable:next line_length
                "For example: a grumpy chef who thinks it earned a Michelin star. Pollen's Space writes the name, the instructions, the greeting and the voice, in place of what the fields below hold."
            ))
        }
    }

    private var avatarSection: some View {
        Section {
            avatarRow
        } header: {
            Text(.reachy("Avatar"))
        } footer: {
            Text(.reachy("The avatar stays on this device, and the robot does not get it."))
        }
    }

    @ViewBuilder
    private var avatarRow: some View {
        switch model.avatar {
        case .none:
            EmptyView()
        case let .queued(jobs):
            progressRow(.reachy("Waiting in the queue of Pollen's Space"))
            LabeledContent(.reachy("Jobs in the queue")) {
                Text(jobs, format: .number)
            }
        case .drawing:
            progressRow(.reachy("Drawing the avatar. This takes about a minute."))
        case let .ready(png):
            HStack(spacing: Space.md) {
                PersonaAvatarDisc(png: png, name: "", size: 64)
                    .accessibilityHidden(true)
                Text(.reachy("The avatar is ready. Save the personality to keep it."))
            }
        case .busy:
            ReachyErrorRow(PersonaGenerationCaption.sentence(for: .busy), retry: retry)
        case let .failed(message):
            ReachyErrorRow(message, retry: retry)
        }
    }

    private func progressRow(_ text: LocalizedStringResource) -> some View {
        HStack(spacing: Space.sm) {
            ProgressView()
            Text(text)
                .foregroundStyle(.secondary)
        }
    }

    private var retry: (() -> Void)? {
        guard model.canRetryAvatar else { return nil }
        return { model.retryAvatar() }
    }
}

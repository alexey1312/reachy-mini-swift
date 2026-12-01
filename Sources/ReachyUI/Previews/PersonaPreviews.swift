import HuggingFaceAuth
import ReachyKit
@testable import ReachyUI
import SwiftUI

/// The personality screens, pushed from the conversation settings.
///
/// Not `private`: Prefire copies each preview body into a generated file, and
/// anything a body names has to be visible target-wide.
@MainActor
extension PreviewScene {
    static func personas(_ model: PersonaListModel) -> some View {
        NavigationHost {
            PersonaListScreen(
                app: .previewConversation,
                session: .preview(runningApp: RobotAppStatus(app: .previewConversation, state: .running)),
                model: model
            )
        }
        .preview()
    }

    /// The account is there only so a signed-out Generate can offer its button; what
    /// the section shows is decided by the generation model each preview hands in.
    static func personaEditor(_ model: PersonaEditorModel) -> some View {
        NavigationHost {
            PersonaEditorScreen(
                app: .previewConversation,
                session: .preview(runningApp: RobotAppStatus(app: .previewConversation, state: .running)),
                model: model,
                list: .preview()
            )
        }
        .environment(account(in: .signedOut))
        .preview()
    }

    /// What Pollen's Space wrote for the idea the generation previews carry.
    static var previewGeneratedDraft: ConversationPersonaDraft {
        ConversationPersonaDraft(
            name: "grumpy_chef",
            // swiftlint:disable:next line_length
            instructions: "## IDENTITY\nYou are a grumpy chef who believes it earned a Michelin star.\n\n## RESPONSE RULES\nAnswer in one or two short sentences.",
            greeting: "Another critic? Sit down.",
            voice: "verse"
        )
    }

    static let previewIdea = "A grumpy chef who thinks it earned a Michelin star"

    /// The personality a person wrote that is in use in the preview catalogue.
    static var previewGuide: ConversationPersona {
        ConversationPersonaCatalogue.preview.personas[2]
    }

    static var previewNoir: ConversationPersona {
        ConversationPersonaCatalogue.preview.personas[1]
    }
}

// Two of the reader's own and two from the app; the one in use carries a badge.
#Preview("Personalities") {
    PreviewScene.personas(.preview())
}

// The app is locked to one profile: no New, no links, and the footer says why.
#Preview("Personalities — locked by the app") {
    PreviewScene.personas(
        .preview(
            ConversationPersonaCatalogue(
                personas: ConversationPersonaCatalogue.preview.personas,
                current: "default",
                startup: "default",
                isLocked: true,
                lockedTo: "default"
            )
        )
    )
}

// Nothing of the reader's own yet.
#Preview("Personalities — none of your own") {
    PreviewScene.personas(
        .preview(
            ConversationPersonaCatalogue(
                personas: Array(ConversationPersonaCatalogue.preview.personas.prefix(2)),
                current: "default",
                startup: "default"
            )
        )
    )
}

// A conversation app without `personalities.all`.
#Preview("Personalities — app too old") {
    PreviewScene.personas(.preview(nil, isUnsupported: true))
}

// An empty page with Save disabled.
#Preview("Personality — new") {
    PreviewScene.personaEditor(.preview())
}

// A draft this device kept from an editor closed unsaved.
#Preview("Personality — restored draft") {
    PreviewScene.personaEditor(
        .preview(
            draft: ConversationPersonaDraft(name: "storyteller", instructions: "You tell short bedtime stories"),
            isRestoredDraft: true
        )
    )
}

// The personality in use: the name is fixed, and the toggle reloads it.
#Preview("Personality — editing the one in use") {
    PreviewScene.personaEditor(
        .preview(.edit(PreviewScene.previewGuide), currentName: PreviewScene.previewGuide.name)
    )
}

// One from the app opens as a copy under a new name.
#Preview("Personality — copy of the app's") {
    PreviewScene.personaEditor(.preview(.copy(of: PreviewScene.previewNoir)))
}

// A name that breaks the app's rule, and the app's own refusal under it.
#Preview("Personality — save refused") {
    PreviewScene.personaEditor(
        .preview(
            draft: ConversationPersonaDraft(name: "garden guide", instructions: "You know every plant."),
            failure: PersonaFailureCaption.sentence(for: .profileExists)
        )
    )
}

// Two of the reader's own, one with the avatar Pollen's Space drew for it on this device.
#Preview("Personalities — generated avatar") {
    PreviewScene.personas(
        .preview(avatars: [PreviewScene.previewGuide.name: PersonaAvatarDisc.previewPNG])
    )
}

// Generate before a sign-in: a sentence and the sign-in button, and the manual fields under it.
#Preview("Personality — generate, signed out") {
    PreviewScene.personaEditor(.preview(generation: .preview(signedIn: false)))
}

// The notice before the first use: where the idea goes, the public gallery, and the avatar on this device.
#Preview("Personality — generate, notice") {
    PreviewScene.personaEditor(.preview(generation: .preview(consented: false)))
}

// The idea is on its way, and the fields wait for the answer.
#Preview("Personality — generating") {
    PreviewScene.personaEditor(
        .preview(generation: .preview(idea: PreviewScene.previewIdea, writing: .writing))
    )
}

// The text is in the fields, and the avatar waits in the Space's queue.
#Preview("Personality — avatar in the queue") {
    PreviewScene.personaEditor(
        .preview(
            draft: PreviewScene.previewGeneratedDraft,
            generation: .preview(idea: PreviewScene.previewIdea, avatar: .queued(jobs: 5))
        )
    )
}

// The avatar is drawn and waits for the save.
#Preview("Personality — avatar ready") {
    PreviewScene.personaEditor(
        .preview(
            draft: PreviewScene.previewGeneratedDraft,
            generation: .preview(idea: PreviewScene.previewIdea, avatar: .ready(PersonaAvatarDisc.previewPNG))
        )
    )
}

// The Space is overloaded: the text stays, and the avatar can be asked again.
#Preview("Personality — Space busy") {
    PreviewScene.personaEditor(
        .preview(
            draft: PreviewScene.previewGeneratedDraft,
            generation: .preview(idea: PreviewScene.previewIdea, avatar: .busy)
        )
    )
}

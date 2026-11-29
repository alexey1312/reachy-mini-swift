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

    static func personaEditor(_ model: PersonaEditorModel) -> some View {
        NavigationHost {
            PersonaEditorScreen(
                app: .previewConversation,
                session: .preview(runningApp: RobotAppStatus(app: .previewConversation, state: .running)),
                model: model,
                list: .preview()
            )
        }
        .preview()
    }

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

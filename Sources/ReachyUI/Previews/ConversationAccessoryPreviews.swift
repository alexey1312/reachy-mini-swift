import ReachyKit
@testable import ReachyUI
import SwiftUI

// The NFC hats (app 1.3.0): the chip on the conversation screen, and the section in the
// conversation settings, one preview per state (project rule 8).
//
// Every other conversation preview is a robot with no reader. Those references hold the
// other half: such a robot shows neither the chip nor its place.

// MARK: The chip

#Preview("Conversation hat — linked") {
    PreviewScene.conversation(
        .preview(
            entries: ConversationModel.previewExchange,
            turn: .speaking,
            level: ConversationLevel(role: .assistant, rms: 0.7),
            accessory: .linked("chef_bot_appetit")
        )
    )
}

#Preview("Conversation hat — blank") {
    PreviewScene.conversation(
        .preview(entries: ConversationModel.previewExchange, turn: .ready, accessory: .blank)
    )
}

#Preview("Conversation hat — unrecognized") {
    PreviewScene.conversation(
        .preview(entries: ConversationModel.previewExchange, turn: .ready, accessory: .unrecognized)
    )
}

// The bar is as tall as it is with a hat on, so nothing moves when one goes on.
#Preview("Conversation hat — nothing on the reader") {
    PreviewScene.conversation(
        .preview(entries: ConversationModel.previewExchange, turn: .ready, accessory: .empty)
    )
}

// MARK: The settings section

#Preview("Conversation settings hat — nothing on the reader") {
    PreviewScene.conversationVoices(.preview(), accessories: .preview(.empty))
}

#Preview("Conversation settings hat — blank") {
    PreviewScene.conversationVoices(.preview(), accessories: .preview(.blank))
}

// The hat carries the personality Reachy uses now, so there is nothing to link.
#Preview("Conversation settings hat — linked") {
    PreviewScene.conversationVoices(.preview(), accessories: .preview(.linked("noir_detective")))
}

// The picker changed the personality while the hat stayed on.
#Preview("Conversation settings hat — another personality") {
    PreviewScene.conversationVoices(.preview(), accessories: .preview(.linked("mars_rover")))
}

#Preview("Conversation settings hat — unrecognized") {
    PreviewScene.conversationVoices(.preview(), accessories: .preview(.unrecognized))
}

#Preview("Conversation settings hat — writing") {
    PreviewScene.conversationVoices(.preview(), accessories: .preview(.blank, isBusy: true))
}

#Preview("Conversation settings hat — refused") {
    PreviewScene.conversationVoices(
        .preview(),
        accessories: .preview(.blank, failure: "The tag could not be written. Hold it still on the reader.")
    )
}

#Preview("Conversation settings hat — personality locked") {
    PreviewScene.conversationVoices(
        .preview(personalities: ConversationPersonalities(
            choices: ["noir_detective"],
            current: "noir_detective",
            isLocked: true,
            lockedTo: "noir_detective"
        )),
        accessories: .preview(.linked("mars_rover"))
    )
}

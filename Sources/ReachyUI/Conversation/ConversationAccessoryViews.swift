import ReachyDesign
import ReachyKit
import SwiftUI

/// The hat Reachy wears, at the end of the conversation's state line. A tap opens the
/// settings, where the hat can be linked and erased.
///
/// **An empty reader keeps the chip's place and draws nothing in it.** The chip is taller
/// than the state line, so without the place the bar would grow under a finger each time a
/// hat goes on. A robot without a reader hands no accessory here, and its bar keeps the
/// height it always had.
struct ConversationAccessoryChip: View {
    let accessory: ConversationAccessory
    let open: () -> Void

    var body: some View {
        // `hidden()` and not a zero opacity: with that and `accessibilityHidden`, VoiceOver
        // still found the button of an empty reader (measured with `axe describe-ui`).
        if accessory.isOnReader {
            chip
        } else {
            chip.hidden()
        }
    }

    private var chip: some View {
        Button(action: open) {
            Label {
                Text(title).lineLimit(1)
            } icon: {
                Image(systemName: symbol)
            }
            .font(Typography.status)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        // The capsule is about 24 pt tall, and a bordered button answers on its capsule
        // alone. The ring around it answers too and takes no place in the layout.
        .padding(.top, Reach.above)
        .padding(.bottom, Reach.below)
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .padding(.top, -Reach.above)
        .padding(.bottom, -Reach.below)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(.reachy("Accessory"))
        .accessibilityValue(Text(title))
        .accessibilityHint(.reachy("Opens the conversation settings"))
        .accessibilityAction(.default, open)
    }

    private var title: String {
        ConversationAccessoryCaption.title(for: accessory)
    }

    private var symbol: String {
        accessory == .unrecognized ? "questionmark" : "hat.widebrim.fill"
    }

    /// Together with the capsule this is `Metrics.minimumHitTarget`. The gap to the
    /// controls below is 8 pt, so the rest of the reach is above, where nothing answers.
    private enum Reach {
        static let above = Space.md
        static let below = Space.sm
    }
}

/// The hat in the conversation settings, with Link and Erase.
///
/// Link writes the personality Reachy uses now, as the app's own pages do, so the choice of
/// personality stays in the one picker above this section.
struct ConversationAccessorySection: View {
    let app: RobotApp
    let session: RobotSession
    let model: ConversationAccessoryModel
    let accessory: ConversationAccessory
    /// The personality in use. Nil until the app has answered.
    let personality: String?
    /// The app refuses both writes while its personality is locked.
    let isLocked: Bool

    @State private var isConfirmingErase = false

    var body: some View {
        Section {
            LabeledContent(.reachy("On the reader")) {
                Text(ConversationAccessoryCaption.state(of: accessory))
            }
            if let personality, model.canLink(to: personality) {
                Button(.reachy("Link to \(ConversationVoiceSheet.prettified(personality))")) {
                    Task { await model.link(to: personality, app: app, session: session) }
                }
                .disabled(isLocked || model.isBusy)
            }
            if model.canErase {
                eraseButton
            }
        } header: {
            Text(.reachy("Accessory"))
        } footer: {
            footer
        }
    }

    private var eraseButton: some View {
        Button(.reachy("Erase accessory"), role: .destructive) {
            isConfirmingErase = true
        }
        .disabled(isLocked || model.isBusy)
        .confirmationDialog(
            Text(model.eraseConfirmation.title),
            isPresented: $isConfirmingErase,
            titleVisibility: .visible
        ) {
            Button(model.eraseConfirmation.confirm, role: .destructive) {
                Task { await model.erase(app: app, session: session) }
            }
        } message: {
            Text(model.eraseConfirmation.message)
        }
    }

    @ViewBuilder
    private var footer: some View {
        if model.isBusy {
            // The app answers only when the tag is written, which can take half a minute.
            Text(.reachy("Keep the accessory on Reachy until this is done."))
        } else if let failure = model.failure {
            Text(failure).foregroundStyle(Tone.warning.style)
        } else if isLocked, accessory.isOnReader {
            Text(.reachy("The app has locked its personality, so an accessory cannot be changed."))
        } else if let explanation = ConversationAccessoryCaption.explanation(
            for: accessory,
            inUse: personality
        ) {
            Text(explanation)
        }
    }
}

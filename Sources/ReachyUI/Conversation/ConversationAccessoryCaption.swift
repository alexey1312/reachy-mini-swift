import ReachyDesign
import ReachyKit

/// The words for what is on the robot's NFC reader.
enum ConversationAccessoryCaption {
    /// For the settings row, which stands under the heading that names the thing.
    static func state(of accessory: ConversationAccessory) -> String {
        switch accessory {
        case .noReader, .empty: String(localized: .reachy("Nothing"))
        case .blank: String(localized: .reachy("Blank"))
        case let .linked(personality): ConversationVoiceSheet.prettified(personality)
        case .unrecognized: String(localized: .reachy("Unrecognized"))
        case let .unknown(state): state
        }
    }

    /// For the chip, which stands alone and has to name the thing it describes.
    static func title(for accessory: ConversationAccessory) -> String {
        switch accessory {
        case .blank: String(localized: .reachy("Blank accessory"))
        case .unrecognized: String(localized: .reachy("Unrecognized accessory"))
        case .noReader, .empty, .linked, .unknown: state(of: accessory)
        }
    }

    /// What the state means, and what the reader can do about it.
    ///
    /// `inUse` is the personality Reachy uses now. It can differ from the hat's, because the
    /// picker changes it while the hat stays on.
    static func explanation(for accessory: ConversationAccessory, inUse: String?) -> String? {
        switch accessory {
        case .empty:
            String(localized: .reachy("Put an accessory on Reachy to see the personality it carries."))
        case .blank:
            String(localized: .reachy("This accessory carries no personality yet. Link it to the one Reachy uses now."))
        case let .linked(personality) where inUse != nil && inUse != personality:
            String(localized: .reachy("Reachy uses another personality now. You can link the accessory to that one."))
        case .linked:
            String(localized: .reachy(
                "Reachy uses this personality while the accessory is on, and its default when you take it off."
            ))
        case .unrecognized:
            String(localized: .reachy("This robot cannot use what the accessory carries. Link it again or erase it."))
        case .noReader, .unknown:
            nil
        }
    }
}

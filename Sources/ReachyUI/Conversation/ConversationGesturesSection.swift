import ReachyDesign
import ReachyKit
import SwiftUI

/// The gestures Reachy makes while it talks and listens (app 1.3.0).
///
/// They are on in a new app, and a robot that starts to move after an update needs a
/// switch within reach. The level shows only while they are on.
struct ConversationGesturesSection: View {
    let app: RobotApp
    let session: RobotSession
    let model: ConversationSettingsModel
    let gestures: ConversationGestures

    var body: some View {
        Section {
            Toggle(.reachy("Gestures while talking"), isOn: isEnabled)
                .disabled(model.isBusy)
            if gestures.isEnabled, let current = gestures.level {
                Picker(.reachy("Expressiveness"), selection: level(current)) {
                    ForEach(ConversationGestures.Level.known, id: \.self) { level in
                        Text(Self.title(of: level)).tag(level)
                    }
                    // A level from a newer app. A picker with no row for its selection
                    // shows nothing.
                    if case let .unknown(name) = current {
                        Text(verbatim: name).tag(current)
                    }
                }
                .disabled(model.isBusy)
            }
        } header: {
            Text(.reachy("Movement"))
        } footer: {
            Text(.reachy("Reachy moves to match what it says and what it hears."))
        }
    }

    static func title(of level: ConversationGestures.Level) -> String {
        switch level {
        case .whenNecessary: String(localized: .reachy("Only for strong feelings"))
        case .whenSure: String(localized: .reachy("When a gesture fits"))
        case .whenUnsure: String(localized: .reachy("More often"))
        case .everySentence: String(localized: .reachy("With every sentence"))
        case let .unknown(name): name
        }
    }

    private var isEnabled: Binding<Bool> {
        Binding(
            get: { gestures.isEnabled },
            set: { enabled in
                Task { await model.setGesturesEnabled(enabled, app: app, session: session) }
            }
        )
    }

    private func level(_ current: ConversationGestures.Level) -> Binding<ConversationGestures.Level> {
        Binding(
            get: { current },
            set: { level in
                Task { await model.setGesturesLevel(level, app: app, session: session) }
            }
        )
    }
}

import ReachyDesign
import ReachyKit
import SwiftUI

/// The language, long-term memory and camera sections of the conversation settings
/// (app 1.2.0), and the movement section (app 1.3.0). A section the app does not have is not drawn.
struct ConversationSettingsSections: View {
    let app: RobotApp
    let session: RobotSession
    @Bindable var model: ConversationSettingsModel

    @State private var isConfirmingClear = false

    var body: some View {
        if let languages = model.languages {
            languageSection(languages)
        }
        if let memory = model.memory {
            memorySection(memory)
        }
        if let vision = model.vision {
            visionSection(vision)
        }
        if let gestures = model.gestures {
            ConversationGesturesSection(app: app, session: session, model: model, gestures: gestures)
        }
        if model.readFailure != nil || model.failure != nil {
            Section {
                if let readFailure = model.readFailure {
                    Text(readFailure).foregroundStyle(Tone.warning.style)
                }
                if let failure = model.failure {
                    Text(failure).foregroundStyle(Tone.warning.style)
                }
            }
        }
    }

    // MARK: Language

    private func languageSection(_ languages: ConversationLanguages) -> some View {
        Section {
            Picker(.reachy("Language"), selection: language) {
                Text(.reachy("Automatic")).tag(ConversationLanguages.automatic)
                if let code = model.unlistedLanguage {
                    Text(verbatim: Self.nativeName(of: code)).tag(code)
                }
                ForEach(languages.choices) { choice in
                    Text(verbatim: "\(choice.flag) \(choice.nativeName)").tag(choice.code)
                }
            }
            .disabled(model.isBusy)
        } header: {
            Text(.reachy("Language"))
        } footer: {
            Text(.reachy("A new language restarts the conversation. Automatic follows the language you speak."))
        }
    }

    /// The name of a language in that language, which is how the listed rows read.
    /// The code itself when the system has no name for it.
    private static func nativeName(of code: String) -> String {
        Locale(identifier: code).localizedString(forLanguageCode: code) ?? code.uppercased()
    }

    private var language: Binding<String> {
        Binding(
            get: { model.currentLanguage },
            set: { code in
                Task { await model.setLanguage(code, app: app, session: session) }
            }
        )
    }

    // MARK: Memory

    private func memorySection(_ memory: ConversationMemory) -> some View {
        Section {
            Toggle(.reachy("Long-term memory"), isOn: memoryEnabled)
                .disabled(model.isBusy)
            if memory.facts.isEmpty {
                Text(.reachy("Reachy remembers nothing yet."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(memory.facts) { fact in
                    Text(fact.text)
                        .swipeActions { forgetButton(fact) }
                        .contextMenu { forgetButton(fact) }
                }
                Button(.reachy("Forget all"), role: .destructive) {
                    isConfirmingClear = true
                }
                .disabled(model.isBusy)
                .confirmationDialog(
                    Text(model.clearConfirmation.title),
                    isPresented: $isConfirmingClear,
                    titleVisibility: .visible
                ) {
                    Button(model.clearConfirmation.confirm, role: .destructive) {
                        Task { await model.clearMemory(app: app, session: session) }
                    }
                } message: {
                    Text(model.clearConfirmation.message)
                }
            }
        } header: {
            Text(.reachy("Memory"))
        } footer: {
            Text(memoryFooter(memory))
        }
    }

    private func forgetButton(_ fact: ConversationMemory.Fact) -> some View {
        Button(.reachy("Forget"), systemImage: "trash", role: .destructive) {
            Task { await model.forget(fact, app: app, session: session) }
        }
        // The model takes one change at a time, and an enabled button would drop the tap.
        .disabled(model.isBusy)
    }

    private func memoryFooter(_ memory: ConversationMemory) -> LocalizedStringResource {
        guard let capacity = memory.capacity else {
            return .reachy("Reachy writes these from what it hears, and keeps them on the robot.")
        }
        return .reachy(
            "Reachy writes these from what it hears, and keeps up to \(capacity) of them on the robot."
        )
    }

    private var memoryEnabled: Binding<Bool> {
        Binding(
            get: { model.memory?.isEnabled ?? false },
            set: { enabled in
                Task { await model.setMemoryEnabled(enabled, app: app, session: session) }
            }
        )
    }

    // MARK: Vision

    private func visionSection(_ vision: ConversationVision) -> some View {
        Section {
            Toggle(.reachy("Let Reachy see"), isOn: visionEnabled)
                .disabled(model.isBusy || vision.isForcedOff)
        } header: {
            Text(.reachy("Camera"))
        } footer: {
            // A disabled control with no reason attached tells the reader nothing.
            if vision.isForcedOff {
                Text(.reachy("The app was started with its camera switched off."))
            } else {
                Text(.reachy("Reachy looks through its camera when the conversation asks for it."))
            }
        }
    }

    private var visionEnabled: Binding<Bool> {
        Binding(
            get: { model.vision?.isEnabled ?? false },
            set: { enabled in
                Task { await model.setVisionEnabled(enabled, app: app, session: session) }
            }
        )
    }
}

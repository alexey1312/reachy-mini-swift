import ReachyDesign
import ReachyKit
import SwiftUI

/// Writes one personality: its name, its instructions, its greeting and its voice.
///
/// Save writes it to the robot with `personalities.save` and closes the screen. The
/// list behind it reads the robot again, so what it shows is what the robot kept.
struct PersonaEditorScreen: View {
    let app: RobotApp
    let session: RobotSession
    let list: PersonaListModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.reachyPreviewMode) private var isPreview
    @State private var model: PersonaEditorModel

    init(app: RobotApp, session: RobotSession, model: PersonaEditorModel, list: PersonaListModel) {
        self.app = app
        self.session = session
        self.list = list
        _model = State(initialValue: model)
    }

    var body: some View {
        Form {
            if model.isRestoredDraft {
                draftSection
            }
            nameSection
            Section {
                TextField(.reachy("Instructions"), text: $model.draft.instructions, axis: .vertical)
                    .lineLimit(6...)
            } header: {
                Text(.reachy("Instructions"))
            } footer: {
                Text(.reachy("Who Reachy is and how it answers. The conversation app gives these to its voice model."))
            }
            Section {
                TextField(.reachy("Greeting"), text: $model.draft.greeting, axis: .vertical)
            } header: {
                Text(.reachy("Greeting"))
            } footer: {
                Text(.reachy("What Reachy says first. Leave it empty for no greeting."))
            }
            voiceSection
            if model.offersApplying {
                Section {
                    Toggle(applyingLabel, isOn: $model.appliesAfterSaving)
                } footer: {
                    Text(.reachy("Reachy restarts its voice to take a personality, which takes a few seconds."))
                }
            }
            if let failure = model.failure {
                Section {
                    ReachyErrorRow(failure)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if model.isSaving {
                    ProgressView()
                } else {
                    Button(.reachy("Save")) {
                        Task { await model.commit(app: app, session: session) }
                    }
                    .disabled(!model.canSave)
                }
            }
        }
        .onChange(of: model.savedName) { _, saved in
            guard saved != nil else { return }
            let applyFailure = model.failure
            Task {
                await list.refresh(app: app, session: session)
                // Saved and not applied: the list says so, because this screen closes.
                if let applyFailure {
                    list.failure = applyFailure
                }
            }
            dismiss()
        }
        .onDisappear {
            guard !isPreview else { return }
            model.leave()
        }
        .task {
            guard !isPreview else { return }
            await model.loadVoices(app: app, session: session)
        }
    }

    // MARK: Sections

    private var draftSection: some View {
        Section {
            Button(.reachy("Start again"), role: .destructive) {
                model.discardDraft()
            }
        } footer: {
            Text(.reachy("This is the personality you started and did not save. It is kept on this device only."))
        }
    }

    private var nameSection: some View {
        Section {
            TextField(.reachy("Name"), text: $model.draft.name)
                .disabled(!model.nameIsEditable)
                .autocorrectionDisabled()
            #if os(iOS) || os(visionOS)
                .textInputAutocapitalization(.never)
            #endif
        } header: {
            Text(.reachy("Name"))
        } footer: {
            nameFooter
        }
    }

    @ViewBuilder
    private var nameFooter: some View {
        if !model.draft.name.isEmpty, !model.nameIsValid {
            Text(.reachy("Use only letters, digits, hyphens and underscores in the name."))
                .foregroundStyle(Tone.warning.style)
        } else if case .copy = model.mode {
            Text(.reachy("This personality comes with the app. Saving writes a copy under this name."))
        } else if model.nameIsEditable {
            Text(.reachy("The robot keeps the name as a folder: letters, digits, hyphens and underscores."))
        } else {
            Text(.reachy("The robot keeps the name as a folder, so it does not change."))
        }
    }

    private var voiceSection: some View {
        Section {
            Picker(.reachy("Voice"), selection: $model.draft.voice) {
                Text(.reachy("The app's default")).tag(String?.none)
                ForEach(model.voiceChoices, id: \.self) { voice in
                    Text(voice).tag(voice as String?)
                }
            }
            if let failure = model.voiceFailure {
                ReachyErrorRow(failure) {
                    Task { await model.loadVoices(app: app, session: session) }
                }
            }
        } header: {
            Text(.reachy("Voice"))
        }
    }

    private var applyingLabel: LocalizedStringResource {
        if case .edit = model.mode {
            return .reachy("Use the changes now")
        }
        return .reachy("Switch to it after saving")
    }

    private var title: String {
        switch model.mode {
        case .create, .copy:
            String(localized: .reachy("New personality"))
        case let .edit(persona):
            ConversationVoiceSheet.prettified(persona.name)
        }
    }
}

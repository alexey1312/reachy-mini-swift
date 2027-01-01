import ReachyDesign
import ReachyKit
import SwiftUI

/// Who Reachy is, what it sounds like, and, from app 1.2.0, the language it listens for,
/// what it remembers and whether it may look.
///
/// Behind a toolbar item rather than in the control bar: these are configuration rather
/// than conversation, `personalities.apply` carries a persist decision that needs a row
/// and a footer of its own, and two pickers in the bar would push the transcript off an
/// iPhone.
struct ConversationVoiceSheet: View {
    let app: RobotApp
    let session: RobotSession
    /// The last personality the app announced (`ConversationModel.announcedPersonality`).
    let announcedPersonality: String?
    /// What is on the robot's NFC reader (`ConversationModel.accessories`).
    let accessories: ConversationAccessoryModel?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.reachyPreviewMode) private var isPreview
    @State private var model: ConversationVoiceModel
    @State private var settings: ConversationSettingsModel

    init(
        app: RobotApp,
        session: RobotSession,
        announcedPersonality: String? = nil,
        accessories: ConversationAccessoryModel? = nil,
        model: ConversationVoiceModel? = nil,
        settings: ConversationSettingsModel? = nil
    ) {
        self.app = app
        self.session = session
        self.announcedPersonality = announcedPersonality
        self.accessories = accessories
        // Resolved here rather than in a defaulted argument: a default whose value is
        // `@MainActor` compiles in the SwiftPM targets and not in the `Apps/` ones.
        _model = State(initialValue: model ?? ConversationVoiceModel())
        _settings = State(initialValue: settings ?? ConversationSettingsModel())
    }

    var body: some View {
        NavigationStack {
            Form {
                personalitySection
                skillsSection
                accessorySection
                voiceSection
                ConversationSettingsSections(app: app, session: session, model: settings)
            }
            .formStyle(.grouped)
            .navigationTitle(.reachy("Conversation settings"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    ReachySheetDismissButton(.done) { dismiss() }
                }
            }
            .task {
                guard !isPreview else { return }
                await model.load(app: app, session: session)
                await settings.load(app: app, session: session)
            }
            .onChange(of: announcedPersonality) { _, name in
                Task {
                    await model.follow(
                        announced: name,
                        app: app,
                        session: session,
                        onPersonalityChange: refreshLanguage
                    )
                }
            }
        }
        .reachySheet()
    }

    // MARK: Personality

    private var personalitySection: some View {
        Section {
            Picker(.reachy("Personality"), selection: personality) {
                ForEach(model.personalities?.choices ?? [], id: \.self) { choice in
                    Text(Self.prettified(choice)).tag(choice as String?)
                }
            }
            .disabled(model.isLocked || model.isBusy)
            Toggle(.reachy("Use it next time too"), isOn: $model.persists)
                .disabled(model.isLocked)
            NavigationLink {
                PersonaListScreen(
                    app: app,
                    session: session,
                    model: PersonaListModel(avatarLibrary: .shared, didChange: {
                        await model.refresh(app: app, session: session, onPersonalityChange: refreshLanguage)
                    })
                )
            } label: {
                Text(.reachy("Edit personalities"))
            }
        } header: {
            Text(.reachy("Personality"))
        } footer: {
            // A disabled control with no reason attached tells the reader nothing to act
            // on, so the lock names what it is locked to.
            if model.isLocked {
                Text(.reachy("The app has locked this to \(Self.prettified(model.lockedTo ?? ""))."))
            } else {
                Text(.reachy("Also makes it the personality Reachy starts with."))
            }
        }
    }

    private var personality: Binding<String?> {
        Binding(
            get: { model.personalities?.current },
            set: { selected in
                guard let selected, selected != model.personalities?.current else { return }
                Task {
                    await model.apply(
                        personality: selected,
                        app: app,
                        session: session,
                        onPersonalityChange: refreshLanguage
                    )
                }
            }
        )
    }

    private func refreshLanguage() async {
        await settings.personalityChanged(app: app, session: session)
    }

    // MARK: Skills

    private var skillsSection: some View {
        Section {
            NavigationLink(.reachy("Skills")) {
                TalkSkillsScreen(app: app, session: session, announcedPersonality: announcedPersonality)
            }
        } footer: {
            Text(.reachy("Search, weather, and your own servers such as Home Assistant."))
        }
    }

    // MARK: Accessory

    @ViewBuilder
    private var accessorySection: some View {
        if let accessories, let accessory = accessories.shown {
            ConversationAccessorySection(
                app: app,
                session: session,
                model: accessories,
                accessory: accessory,
                personality: model.personalities?.current,
                isLocked: model.isLocked
            )
        }
    }

    // MARK: Voice

    private var voiceSection: some View {
        Section {
            Picker(.reachy("Voice"), selection: voice) {
                // Added only when the robot is using something the list does not have —
                // set through the app's own page, most likely. It cannot be *chosen*: it
                // is a state to report, and picking it would have nothing to write.
                if model.hasUnlistedVoice {
                    Text(.reachy("Set on the robot")).tag(String?.none)
                }
                ForEach(model.voices, id: \.self) { choice in
                    Text(choice).tag(choice as String?)
                }
            }
            .disabled(model.isBusy)
        } header: {
            Text(.reachy("Voice"))
        } footer: {
            // The failure sits beside the controls and never replaces them: these pickers
            // are the whole reason this sheet exists, so hiding them would leave a sheet
            // with nothing in it and nothing said.
            if let failure = model.failure {
                Text(failure).foregroundStyle(Tone.warning.style)
            } else if model.hasUnlistedVoice {
                Text(.reachy("Reachy is using a voice that is not in this list."))
            }
        }
    }

    private var voice: Binding<String?> {
        Binding(
            get: { model.hasUnlistedVoice ? nil : model.currentVoice },
            set: { selected in
                guard let selected, selected != model.currentVoice else { return }
                Task { await model.apply(voice: selected, app: app, session: session) }
            }
        )
    }

    /// `noir_detective` is a directory name, not a title. The app's own web client does
    /// the same thing, and there is no route that answers a display name.
    static func prettified(_ name: String) -> String {
        name
            .replacingOccurrences(of: "user_personalities/", with: "")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }
}

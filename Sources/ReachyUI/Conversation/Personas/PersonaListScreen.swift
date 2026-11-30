import HuggingFaceAuth
import ReachyDesign
import ReachyKit
import SwiftUI

/// The personalities on the robot: the ones a person wrote, and the ones the app ships.
///
/// Pushed from the conversation settings. A row a person wrote opens the editor;
/// a row the app ships opens it as a copy, because the app keeps those read-only.
struct PersonaListScreen: View {
    let app: RobotApp
    let session: RobotSession

    @Environment(\.reachyPreviewMode) private var isPreview
    @Environment(HFAccount.self) private var account: HFAccount?
    @State private var model: PersonaListModel
    @State private var deleting: ConversationPersona?

    init(app: RobotApp, session: RobotSession, model: PersonaListModel? = nil) {
        self.app = app
        self.session = session
        _model = State(initialValue: model ?? PersonaListModel(avatarStore: .default))
    }

    var body: some View {
        Form {
            if model.isUnsupported {
                Section {
                    Text(.reachy("Update the conversation app on the robot to edit its personalities here."))
                        .foregroundStyle(.secondary)
                }
            } else if model.isLoading {
                Section {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            } else {
                if let failure = model.failure {
                    Section {
                        ReachyErrorRow(failure) {
                            Task { await model.retry(app: app, session: session) }
                        }
                    }
                }
                if model.catalogue != nil {
                    ownSection
                    builtInSection
                }
            }
        }
        .disabled(model.isBusy)
        .formStyle(.grouped)
        .navigationTitle(.reachy("Personalities"))
        .toolbar {
            if model.catalogue != nil, !model.isLocked {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink {
                        editor(.create)
                    } label: {
                        Label(.reachy("New personality"), systemImage: "plus")
                    }
                    .disabled(model.isBusy)
                }
            }
        }
        .confirmationDialog(
            Text(.reachy("Delete this personality?")),
            isPresented: isConfirmingDelete,
            titleVisibility: .visible,
            presenting: deleting
        ) { persona in
            Button(.reachy("Delete"), role: .destructive) {
                Task { await model.remove(persona, app: app, session: session) }
            }
        } message: { _ in
            Text(.reachy("The robot forgets it, and nothing brings it back."))
        }
        .task {
            guard !isPreview else { return }
            await model.load(app: app, session: session)
        }
    }

    // MARK: Sections

    private var ownSection: some View {
        Section {
            if model.userMade.isEmpty {
                Text(.reachy("No personality of your own yet."))
                    .foregroundStyle(.secondary)
            }
            ForEach(model.userMade) { persona in
                row(persona, opening: .edit(persona))
                    .swipeActions { deleteButton(persona) }
                    .contextMenu { deleteButton(persona) }
            }
        } header: {
            Text(.reachy("Yours"))
        } footer: {
            // A disabled control with no reason attached tells the reader nothing.
            if model.isLocked {
                Text(.reachy("The conversation app has locked its personality, so it cannot be changed."))
            } else {
                Text(.reachy("The robot keeps these. Reachy cannot forget the one in use or the one it starts with."))
            }
        }
    }

    private var builtInSection: some View {
        Section {
            ForEach(model.builtIn) { persona in
                row(persona, opening: .copy(of: persona))
            }
        } header: {
            Text(.reachy("From the app"))
        } footer: {
            Text(.reachy("These come with the conversation app. A change to one is saved under a new name."))
        }
    }

    @ViewBuilder
    private func row(_ persona: ConversationPersona, opening mode: PersonaEditorModel.Mode) -> some View {
        let isInUse = model.catalogue?.current == persona.name
        if model.isLocked {
            PersonaRow(persona: persona, isInUse: isInUse, avatar: model.avatars[persona.name])
        } else {
            NavigationLink {
                editor(mode)
            } label: {
                PersonaRow(persona: persona, isInUse: isInUse, avatar: model.avatars[persona.name])
            }
        }
    }

    @ViewBuilder
    private func deleteButton(_ persona: ConversationPersona) -> some View {
        if model.canDelete(persona) {
            Button(.reachy("Delete"), systemImage: "trash", role: .destructive) {
                deleting = persona
            }
        }
    }

    private func editor(_ mode: PersonaEditorModel.Mode) -> some View {
        PersonaEditorScreen(
            app: app,
            session: session,
            model: PersonaEditorModel(
                mode: mode,
                currentName: model.catalogue?.current,
                generation: mode == .create ? generation() : nil,
                takenNames: Set(model.userMade.map(\.bareName))
            ),
            list: model
        )
    }

    /// Pollen's Space for a new personality. The sign-in is read through the
    /// account, so the editor follows it; the avatar goes to this list's store.
    private func generation() -> PersonaGenerationModel {
        let account = account
        let list = model
        return PersonaGenerationModel(
            signedIn: {
                if case .signedIn = account?.state {
                    return true
                }
                return false
            },
            keep: { png, name in await list.adoptAvatar(png, named: name) }
        )
    }

    private var isConfirmingDelete: Binding<Bool> {
        Binding(
            get: { deleting != nil },
            set: { isPresented in
                if !isPresented {
                    deleting = nil
                }
            }
        )
    }
}

/// One personality: its avatar or its letter, its name, and the start of its instructions.
struct PersonaRow: View {
    let persona: ConversationPersona
    let isInUse: Bool
    /// The avatar Pollen's Space drew for it, when this device keeps one.
    var avatar: Data?

    var body: some View {
        HStack(spacing: Space.md) {
            PersonaAvatarDisc(png: avatar, name: ConversationVoiceSheet.prettified(persona.name))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(ConversationVoiceSheet.prettified(persona.name))
                    .font(Typography.rowTitle)
                Text(persona.instructions)
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: Space.sm)
            if isInUse {
                ReachyBadge(.reachy("In use"), tone: .success)
            }
        }
    }
}

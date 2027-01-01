import ReachyDesign
import ReachyKit
import SwiftUI

/// What Reachy can do in a conversation, one switch for each tool, and where the tools come from.
///
/// The switches belong to one personality, and the picker at the top says which.
/// The sources belong to the robot: every personality can use them.
struct TalkSkillsScreen: View {
    let app: RobotApp
    let session: RobotSession
    /// The last personality the app announced (`ConversationModel.announcedPersonality`).
    let announcedPersonality: String?

    @Environment(\.reachyPreviewMode) private var isPreview
    @State private var model: TalkSkillsModel
    @State private var isConfirmingReset = false
    @State private var removing: ConversationToolSources.Source?
    @State private var refreshing: String?

    init(
        app: RobotApp,
        session: RobotSession,
        announcedPersonality: String? = nil,
        model: TalkSkillsModel? = nil
    ) {
        self.app = app
        self.session = session
        self.announcedPersonality = announcedPersonality
        _model = State(initialValue: model ?? TalkSkillsModel())
    }

    private var state: TalkSkills {
        model.state
    }

    var body: some View {
        ScrollViewReader { scroller in
            form
                .onChange(of: state.offer) { _, offer in
                    guard offer != nil else { return }
                    withAnimation { scroller.scrollTo(Notice.offer, anchor: .center) }
                }
                .onChange(of: state.problem) { _, problem in
                    guard problem != nil else { return }
                    withAnimation { scroller.scrollTo(Notice.problem, anchor: .center) }
                }
        }
    }

    /// The rows that appear at the top as the answer to something done far below it:
    /// the sources are the last section, and an answer out of sight reads as no answer.
    private enum Notice: Hashable {
        case offer
        case problem
    }

    private var form: some View {
        Form {
            if state.isUnsupported {
                Section {
                    Text(.reachy("Update the conversation app on the robot to choose its skills here."))
                        .foregroundStyle(.secondary)
                }
            } else {
                content
            }
        }
        .formStyle(.grouped)
        .navigationTitle(.reachy("Skills"))
        .modifier(SkillSourceActions(
            app: app,
            session: session,
            model: model,
            removing: $removing,
            refreshing: $refreshing,
            remove: { perform(.remove(name: $0)) }
        ))
        .task(id: LoadKey(robot: session.connectedRobotID, personality: announcedPersonality)) {
            guard !isPreview else { return }
            await model.load(app: app, session: session)
        }
    }

    /// A personality that something else changed moves "in use" to another one.
    private struct LoadKey: Equatable {
        let robot: String?
        let personality: String?
    }

    @ViewBuilder
    private var content: some View {
        if !state.profiles.isEmpty {
            personalitySection
        }
        if let problem = state.problem {
            Section {
                ReachyErrorRow(problem.message)
                    .id(Notice.problem)
            } header: {
                if let profile = problem.profile, profile != state.profile {
                    Text(ConversationVoiceSheet.prettified(profile))
                }
            }
        }
        if let offer = state.offer {
            offerSection(offer)
        }
        if let failure = state.accessFailure {
            Section {
                ReachyErrorRow(failure) { reload() }
            }
        }
        if let access = state.access {
            ForEach(SkillGroup.groups(of: access)) { group in
                SkillGroupSection(group: group, state: state) { tool, isOn in
                    perform(.toggle(tool: tool, isOn: isOn))
                }
            }
        } else if state.accessFailure == nil {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        if state.access != nil || state.sources != nil {
            SkillSourcesSection(
                app: app,
                session: session,
                model: model,
                reload: reload,
                removing: $removing,
                refreshing: $refreshing
            )
        }
        if state.access?.isCustomized == true {
            resetSection
        }
    }

    // MARK: Personality

    private var personalitySection: some View {
        Section {
            Picker(.reachy("Personality"), selection: profile) {
                ForEach(state.profiles) { profile in
                    Text(ConversationVoiceSheet.prettified(profile.id)).tag(profile.id as String?)
                }
            }
        } footer: {
            if let access = state.access {
                if !access.isEditable {
                    Text(.reachy("The conversation app has locked its skills."))
                } else if access.isActive {
                    Text(.reachy("Reachy uses this personality now. A change can restart the conversation."))
                } else {
                    Text(.reachy("A change applies the next time Reachy uses this personality."))
                }
            }
        }
    }

    private var profile: Binding<String?> {
        Binding(
            get: { state.profile },
            set: { selected in
                guard let selected else { return }
                perform(.choose(profile: selected))
            }
        )
    }

    // MARK: Offer

    private func offerSection(_ offer: TalkSkills.Offer) -> some View {
        Section {
            ForEach(tools(of: offer)) { tool in
                Text(SkillCaption.words(for: tool).title)
            }
            Button(.reachy("Turn on for this personality")) { perform(.acceptOffer) }
                .disabled(!state.canToggle)
                .id(Notice.offer)
            Button(.reachy("Not now")) { perform(.declineOffer) }
        } header: {
            Text(.reachy("New skills"))
        } footer: {
            Text(.reachy("They are off now. You can also turn them on one at a time below."))
        }
    }

    private func tools(of offer: TalkSkills.Offer) -> [ConversationTool] {
        state.access?.available.filter { offer.tools.contains($0.id) } ?? []
    }

    // MARK: Defaults

    private var resetSection: some View {
        Section {
            Button(.reachy("Restore the original skills"), role: .destructive) {
                isConfirmingReset = true
            }
            .disabled(!state.canReset)
            .confirmationDialog(
                Text(SkillConfirmation.reset.title),
                isPresented: $isConfirmingReset,
                titleVisibility: .visible
            ) {
                Button(SkillConfirmation.reset.confirm, role: .destructive) { perform(.reset) }
            } message: {
                Text(SkillConfirmation.reset.message)
            }
        }
    }

    private func reload() {
        Task { await model.load(app: app, session: session) }
    }

    private func perform(_ event: TalkSkills.Event) {
        Task { await model.send(event, app: app, session: session) }
    }
}

/// The copy of the two dialogs, because a dialog captures as nothing in a reference image.
enum SkillConfirmation {
    static var reset: Confirmation {
        Confirmation(
            title: .reachy("Go back to the original skills?"),
            message: .reachy("This personality goes back to the skills it came with."),
            confirm: .reachy("Restore")
        )
    }

    static func remove(_ source: ConversationToolSources.Source) -> Confirmation {
        Confirmation(
            title: .reachy("Remove this source?"),
            message: source.isServer
                ? .reachy("Its skills turn off in every personality, and the robot deletes the token you gave it.")
                : .reachy("Its skills turn off in every personality."),
            confirm: .reachy("Remove")
        )
    }
}

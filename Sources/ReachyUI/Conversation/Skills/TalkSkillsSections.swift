import ReachyDesign
import ReachyKit
import SwiftUI

/// Tools that come from one place, under a name a reader knows.
struct SkillGroup: Identifiable, Equatable {
    enum Place: Hashable {
        /// Search, weather and the like: the Spaces that come with the app.
        case online
        case source(String)
        case external
        case builtIn
        case missing
    }

    let place: Place
    var tools: [ConversationTool]

    var id: Place { place }

    /// What people look for comes first, and the app's own long list after it.
    static func groups(of access: ConversationToolAccess) -> [SkillGroup] {
        var groups: [SkillGroup] = []
        func add(_ tool: ConversationTool, to place: Place) {
            if let index = groups.firstIndex(where: { $0.place == place }) {
                groups[index].tools.append(tool)
            } else {
                groups.append(SkillGroup(place: place, tools: [tool]))
            }
        }
        for tool in access.available {
            switch tool.kind {
            case .source where SkillCaption.isBundled(tool.source): add(tool, to: .online)
            case .source: add(tool, to: .source(tool.source))
            case .builtIn: add(tool, to: .builtIn)
            case .external, .unknown: add(tool, to: .external)
            }
        }
        for id in access.unavailable {
            add(ConversationTool(id: id, kind: .unknown("unavailable"), source: ""), to: .missing)
        }
        return groups.sorted { $0.rank < $1.rank }
    }

    private var rank: Int {
        switch place {
        case .online: 0
        case .source: 1
        case .external: 2
        case .builtIn: 3
        case .missing: 4
        }
    }

    var title: String {
        switch place {
        case .online: String(localized: .reachy("From the internet"))
        case let .source(name): SkillCaption.title(ofSource: name)
        case .external: String(localized: .reachy("Added on the robot"))
        case .builtIn: String(localized: .reachy("Built in"))
        case .missing: String(localized: .reachy("No longer there"))
        }
    }

    var footer: LocalizedStringResource? {
        switch place {
        case .online: .reachy("Reachy sends your question to these services to answer it.")
        case .missing: .reachy("The source of these skills is gone. Turn them off to clear the list.")
        case .source, .external, .builtIn: nil
        }
    }
}

struct SkillGroupSection: View {
    let group: SkillGroup
    let state: TalkSkills
    let toggle: (String, Bool) -> Void

    var body: some View {
        Section {
            ForEach(group.tools) { tool in
                Toggle(isOn: isOn(tool.id)) { label(tool) }
                    .disabled(!state.canToggle)
            }
        } header: {
            Text(group.title)
        } footer: {
            if let footer = group.footer {
                Text(footer)
            }
        }
    }

    private func isOn(_ tool: String) -> Binding<Bool> {
        Binding(get: { state.isOn(tool) }, set: { toggle(tool, $0) })
    }

    @ViewBuilder
    private func label(_ tool: ConversationTool) -> some View {
        if group.place == .missing {
            Text(SkillCaption.title(ofMissing: tool.id))
        } else {
            let words = SkillCaption.words(for: tool)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(words.title)
                if let detail = words.detail {
                    // A server writes this for the model, and it can be a whole page.
                    Text(detail)
                        .font(Typography.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
        }
    }
}

/// The Spaces and the servers on the robot, with Refresh, Remove and Add.
struct SkillSourcesSection: View {
    let app: RobotApp
    let session: RobotSession
    let model: TalkSkillsModel
    let reload: () -> Void
    @Binding var removing: ConversationToolSources.Source?
    /// The server whose address the reader writes again.
    @Binding var refreshing: String?

    private var state: TalkSkills {
        model.state
    }

    var body: some View {
        Section {
            if let failure = state.sourcesFailure {
                ReachyErrorRow(failure, retry: reload)
            }
            if let sources = state.sources {
                if sources.sources.isEmpty {
                    Text(.reachy("No sources yet."))
                        .foregroundStyle(.secondary)
                }
                ForEach(sources.sources) { source in
                    row(source)
                }
                if sources.isEditable {
                    NavigationLink(.reachy("Add a source")) {
                        AddSkillScreen(app: app, session: session, skills: model)
                    }
                    .disabled(!state.canChangeSources)
                }
            } else if state.sourcesFailure == nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } header: {
            Text(.reachy("Sources"))
        } footer: {
            Text(.reachy("The robot keeps the sources, and every personality can use them."))
        }
    }

    private func row(_ source: ConversationToolSources.Source) -> some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(SkillCaption.title(ofSource: source.name))
                Text(detail(of: source))
                    .font(Typography.detail)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.sm)
            if isChanging(source) {
                ProgressView()
            } else if state.sources?.isEditable == true {
                menu(source)
            }
        }
    }

    private func menu(_ source: ConversationToolSources.Source) -> some View {
        Menu {
            Button(.reachy("Refresh"), systemImage: "arrow.clockwise") { refresh(source) }
                .disabled(source.isServer && state.takesServers == false)
            Button(.reachy("Remove"), systemImage: "trash", role: .destructive) { removing = source }
        } label: {
            Image(systemName: "ellipsis.circle")
                .frame(minWidth: Metrics.minimumHitTarget, minHeight: Metrics.minimumHitTarget)
                .contentShape(.rect)
        }
        .accessibilityLabel(.reachy("More"))
        .disabled(!state.canChangeSources)
    }

    /// The app reads a Space again by its name. A server it reads only by its address,
    /// which the list leaves out.
    private func refresh(_ source: ConversationToolSources.Source) {
        guard !source.isServer else {
            refreshing = source.name
            return
        }
        Task { _ = await model.add(.space(source.name), allowsPlainLink: false, app: app, session: session) }
    }

    private func isChanging(_ source: ConversationToolSources.Source) -> Bool {
        switch state.changingSource {
        case let .install(name, _), let .remove(name): name == source.name
        default: false
        }
    }

    private func detail(of source: ConversationToolSources.Source) -> String {
        let kind = source.isServer ? String(localized: .reachy("Own server")) : source.name
        return "\(kind) · \(String(localized: .reachy("Skills"))): \(source.toolCount)"
    }
}

/// The question before a removal, and the form that reads a server again.
///
/// On the whole form and not on the section: a modifier on a `Section` makes the section
/// one row.
struct SkillSourceActions: ViewModifier {
    let app: RobotApp
    let session: RobotSession
    let model: TalkSkillsModel
    @Binding var removing: ConversationToolSources.Source?
    @Binding var refreshing: String?
    let remove: (String) -> Void

    func body(content: Content) -> some View {
        content
            .navigationDestination(item: $refreshing) { name in
                AddSkillScreen(app: app, session: session, skills: model, model: AddSkillModel(refreshing: name))
            }
            .confirmationDialog(
                Text(.reachy("Remove this source?")),
                isPresented: isConfirmingRemoval,
                titleVisibility: .visible,
                presenting: removing
            ) { source in
                Button(SkillConfirmation.remove(source).confirm, role: .destructive) { remove(source.name) }
            } message: { source in
                Text(SkillConfirmation.remove(source).message)
            }
    }

    private var isConfirmingRemoval: Binding<Bool> {
        Binding(
            get: { removing != nil },
            set: { isPresented in
                if !isPresented {
                    removing = nil
                }
            }
        )
    }
}

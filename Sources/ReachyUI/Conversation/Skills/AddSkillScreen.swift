import ReachyDesign
import ReachyKit
import SwiftUI

/// Adds a source of skills: an MCP server by its address, or a Hugging Face Space.
struct AddSkillScreen: View {
    let app: RobotApp
    let session: RobotSession
    let skills: TalkSkillsModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.reachyPreviewMode) private var isPreview
    @State private var model: AddSkillModel
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case space, address, alias, token
    }

    init(app: RobotApp, session: RobotSession, skills: TalkSkillsModel, model: AddSkillModel? = nil) {
        self.app = app
        self.session = session
        self.skills = skills
        _model = State(initialValue: model ?? AddSkillModel())
    }

    var body: some View {
        Form {
            if model.refreshing == nil {
                kindSection
            }
            switch model.kind {
            case .server where skills.state.takesServers == false:
                Section {
                    Text(SkillFailureCaption.updateForServers)
                        .foregroundStyle(.secondary)
                }
            case .server:
                addressSection
                tokenSection
                if model.refreshing == nil {
                    HomeAssistantGuide { model.fillInHomeAssistant() }
                }
            case .space:
                spaceSection
            }
            if offersAdd {
                addSection
            }
        }
        .formStyle(.grouped)
        .navigationTitle(model.refreshing == nil ? .reachy("Add a source") : .reachy("Refresh skills"))
        .disabled(model.isAdding)
        .onChange(of: focus) { old, _ in
            if old != nil {
                model.hasLeftField = true
            }
        }
        .onDisappear {
            // A snapshot takes the view down and up again before the picture.
            guard !isPreview else { return }
            model.forget()
        }
    }

    private var kindSection: some View {
        Section {
            Picker(.reachy("Source"), selection: $model.kind) {
                Text(.reachy("Own server")).tag(AddSkillModel.Kind.server)
                Text(.reachy("Hugging Face Space")).tag(AddSkillModel.Kind.space)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        } footer: {
            Text(.reachy("The robot connects to the source itself and sends it what the skill needs."))
        }
    }

    private var spaceSection: some View {
        Section {
            TextField(text: $model.space, prompt: Text(verbatim: "owner/name")) { Text(.reachy("Hugging Face Space")) }
                .focused($focus, equals: .space)
                .plainEntry()
        } header: {
            Text(.reachy("Hugging Face Space"))
        } footer: {
            if let mistake = model.mistake {
                Text(mistake).foregroundStyle(Tone.warning.style)
            } else {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The Space has to offer its tools over MCP. Anyone can publish one, so add only those you trust."
                    )
                )
            }
        }
    }

    // MARK: Server

    private var addressSection: some View {
        Section {
            TextField(text: $model.address, prompt: Text(verbatim: "https://example.com/mcp")) {
                Text(.reachy("Address"))
            }
            .focused($focus, equals: .address)
            .plainEntry()
            TextField(.reachy("Short name, for example home"), text: $model.alias)
                .focused($focus, equals: .alias)
                .plainEntry()
                .disabled(model.refreshing != nil)
        } header: {
            Text(.reachy("Address and name"))
        } footer: {
            if let mistake = model.mistake {
                Text(mistake).foregroundStyle(Tone.warning.style)
            } else if model.refreshing != nil {
                Text(.reachy("The robot does not show the address of a server, so write it again."))
            } else {
                Text(.reachy("Do not put a password or a key in the address. Use the token for it."))
            }
        }
    }

    private var tokenSection: some View {
        Section {
            SecureField(.reachy("Token, if the server needs one"), text: $model.token)
                .focused($focus, equals: .token)
                .plainEntry()
                .privacySensitive()
            if model.asksAboutPlainHTTP {
                consent(
                    .reachy("Allow plain HTTP"),
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The robot will send the token to this server without encryption. Anyone on the network can read it."
                    ),
                    isOn: $model.agreesToPlainHTTP
                )
            }
            if model.asksAboutPlainLink(session.conversationTokenRoute) {
                consent(
                    .reachy("Send it over the local network"),
                    .reachy(
                        // swiftlint:disable:next line_length
                        "There is no encrypted connection to the robot now. Anyone on this network can read what you send."
                    ),
                    isOn: $model.agreesToPlainLink
                )
            }
        } header: {
            Text(.reachy("Token"))
        } footer: {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(
                    .reachy(
                        // swiftlint:disable:next line_length
                        "The token goes to the robot, which keeps it. This device does not save it and cannot show it again."
                    )
                )
                if model.refreshing != nil {
                    Text(.reachy("Leave it empty to keep the token that the robot has."))
                }
                if session.conversationTokenRoute == .encryptedOnDemand, !model.needsPlainLink {
                    Text(
                        .reachy("It travels to the robot encrypted, so other devices on the network cannot listen in.")
                    )
                }
            }
        }
    }

    private func consent(
        _ title: LocalizedStringResource,
        _ warning: LocalizedStringResource,
        isOn: Binding<Bool>
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                Text(warning)
                    .font(Typography.detail)
                    .foregroundStyle(Tone.warning.style)
            }
        }
    }

    // MARK: Add

    private var offersAdd: Bool {
        model.kind == .space || skills.state.takesServers != false
    }

    private var addSection: some View {
        Section {
            Button {
                focus = nil
                Task {
                    if await model.add(to: skills, app: app, session: session) {
                        dismiss()
                    }
                }
            } label: {
                HStack {
                    Text(model.refreshing == nil ? .reachy("Add") : .reachy("Refresh"))
                    if model.isAdding {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(!model.canAdd(over: session.conversationTokenRoute) || !skills.state.canChangeSources)
        } footer: {
            if model.isAdding {
                Text(.reachy("The robot asks the source what it can do. This can take up to a minute."))
            } else if let failure = model.failure {
                Text(failure).foregroundStyle(Tone.warning.style)
            } else {
                Text(.reachy("New skills stay off until you turn them on."))
            }
        }
    }
}

/// How to connect Home Assistant so that Reachy controls only what the owner picked.
struct HomeAssistantGuide: View {
    @State var isExpanded = false
    let fillIn: () -> Void

    var body: some View {
        Section {
            DisclosureGroup(String(localized: .reachy("Connect Home Assistant")), isExpanded: $isExpanded) {
                step(1, .reachy("In Home Assistant, add the Model Context Protocol integration."))
                step(2, .reachy("Expose to Assist only the devices that anyone near Reachy may control."))
                step(3, .reachy("Create a user who is not an administrator, and sign in as that user."))
                step(
                    4,
                    .reachy(
                        "In that user's profile, under Security, create a long-lived access token and paste it above."
                    )
                )
                Button(.reachy("Fill in the usual address"), action: fillIn)
            }
        } footer: {
            Text(.reachy("Keep /assist at the end of the address. It limits Reachy to the devices that you exposed."))
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringResource) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "\(number).circle")
        }
    }
}

private extension View {
    /// An address, a name or a token: nothing corrects it or starts it with a capital.
    func plainEntry() -> some View {
        autocorrectionDisabled()
        #if os(iOS) || os(visionOS)
            .textInputAutocapitalization(.never)
        #endif
    }
}

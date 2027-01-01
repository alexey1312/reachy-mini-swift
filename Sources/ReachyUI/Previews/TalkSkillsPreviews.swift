import ReachyDesign
import ReachyKit
@testable import ReachyUI
import SwiftUI

/// The skills of a conversation, pushed from the conversation settings.
///
/// Not `private`: Prefire copies each preview body into a generated file, and
/// anything a body names has to be visible target-wide.
@MainActor
extension PreviewScene {
    /// On the local network, with a robot that opens its encrypted channel.
    static var skillsSession: RobotSession {
        let session = RobotSession.preview(runningApp: RobotAppStatus(app: .previewConversation, state: .running))
        session.openEncryptedConversation = { _ in nil }
        return session
    }

    /// The state after the robot answered, and after `events`.
    static func skills(
        _ access: ConversationToolAccess = .preview,
        sources: ConversationToolSources = .preview,
        takesServers: Bool = true,
        then events: [TalkSkills.Event] = []
    ) -> TalkSkills {
        var state = TalkSkills()
        // The first reading has the numbers 1 and 2, and a write after it has 3.
        let answers: [TalkSkills.Event] = [
            .load, .accessRead(1, .success(access)), .sourcesRead(2, .success(sources)), .serversAsked(takesServers),
        ]
        for event in answers + events {
            _ = state.update(event)
        }
        return state
    }

    /// The state after a first reading that failed.
    static func skills(failing failure: TalkSkills.Failure) -> TalkSkills {
        var state = TalkSkills()
        for event in [.load, .accessRead(1, .failure(failure)), .sourcesRead(2, .failure(failure))]
            as [TalkSkills.Event]
        {
            _ = state.update(event)
        }
        return state
    }

    static func talkSkills(_ state: TalkSkills) -> some View {
        NavigationHost {
            TalkSkillsScreen(app: .previewConversation, session: skillsSession, model: TalkSkillsModel(state: state))
        }
        .preview()
    }

    /// The list of sources alone, which is below the fold of the whole screen on a phone.
    static func skillSources(_ state: TalkSkills) -> some View {
        NavigationHost {
            Form {
                SkillSourcesSection(
                    app: .previewConversation,
                    session: skillsSession,
                    model: TalkSkillsModel(state: state),
                    reload: {},
                    removing: .constant(nil),
                    refreshing: .constant(nil)
                )
            }
            .formStyle(.grouped)
        }
        .preview()
    }

    static func addSkill(_ model: AddSkillModel, takesServers: Bool = true) -> some View {
        NavigationHost {
            AddSkillScreen(
                app: .previewConversation,
                session: skillsSession,
                skills: TalkSkillsModel(state: skills(takesServers: takesServers)),
                model: model
            )
        }
        .preview()
    }
}

// Search and weather first, then the owner's server, then what the app brings.
#Preview("Skills") {
    PreviewScene.talkSkills(PreviewScene.skills())
}

#Preview("Skills — loading") {
    PreviewScene.talkSkills(TalkSkills())
}

#Preview("Skills — locked by the app") {
    PreviewScene.talkSkills(
        PreviewScene.skills(
            ConversationToolAccess(
                profile: "default",
                isEditable: false,
                profiles: [.init(id: "default", isActive: true)],
                enabled: ["dance"],
                available: ConversationToolAccess.preview.available
            ),
            sources: ConversationToolSources(sources: ConversationToolSources.preview.sources, isEditable: false)
        )
    )
}

// Conversation app 0.x has none of these methods.
#Preview("Skills — an older app") {
    PreviewScene.talkSkills(PreviewScene.skills(failing: .unsupported))
}

#Preview("Skills — the app does not answer") {
    PreviewScene.talkSkills(PreviewScene.skills(failing: .unanswered(SkillFailureCaption.unanswered)))
}

// The save failed: the switch is back where the robot has it.
#Preview("Skills — a change failed") {
    PreviewScene.talkSkills(
        PreviewScene.skills(then: [
            .toggle(tool: "pollen_robotics_reachy_mini_weather_tool__get_weather", isOn: true),
            .accessWritten(3, .failure(.unanswered(SkillFailureCaption.unanswered))),
        ])
    )
}

// A server was just added. Its two tools are off.
#Preview("Skills — new skills to turn on") {
    PreviewScene.talkSkills(
        PreviewScene.skills(
            ConversationToolAccess(
                profile: "noir_detective",
                isActive: false,
                profiles: ConversationToolAccess.preview.profiles,
                enabled: ["dance"],
                available: ConversationToolAccess.preview.available
            ),
            sources: ConversationToolSources(sources: []),
            then: [
                .install(name: "hass"),
                .sourcesWritten(3, .success(.preview)),
                .accessRead(4, .success(
                    ConversationToolAccess(
                        profile: "noir_detective",
                        isActive: false,
                        profiles: ConversationToolAccess.preview.profiles,
                        enabled: ["dance"],
                        available: ConversationToolAccess.preview.available
                    )
                )),
            ]
        )
    )
}

// A source is gone and its tool is still on.
#Preview("Skills — a source is gone") {
    PreviewScene.talkSkills(
        PreviewScene.skills(
            ConversationToolAccess(
                profile: "default",
                profiles: [.init(id: "default", isActive: true)],
                enabled: ["dance", "old_lab__read_sensor"],
                available: [ConversationTool(id: "dance")],
                unavailable: ["old_lab__read_sensor"]
            ),
            sources: ConversationToolSources(sources: [])
        )
    )
}

#Preview("Skill sources") {
    PreviewScene.skillSources(PreviewScene.skills())
}

#Preview("Skill sources — removing one") {
    PreviewScene.skillSources(PreviewScene.skills(then: [.remove(name: "hass")]))
}

#Preview("Add a source — server") {
    PreviewScene.addSkill(.preview())
}

// Plain HTTP with a token: the robot needs an agreement, and Add waits for it.
#Preview("Add a source — Home Assistant over plain HTTP") {
    PreviewScene.addSkill(
        .preview(address: AddSkillModel.homeAssistantAddress, alias: "home", hasToken: true)
    )
}

// The encrypted channel did not open. Nothing was sent.
#Preview("Add a source — no encrypted link") {
    PreviewScene.addSkill(
        .preview(
            address: "https://home.example.com/api/mcp/assist",
            alias: "home",
            hasToken: true,
            needsPlainLink: true
        )
    )
}

#Preview("Add a source — password in the address") {
    PreviewScene.addSkill(.preview(address: "https://me:word@example.com/mcp", hasLeftField: true))
}

#Preview("Add a source — adding") {
    PreviewScene.addSkill(
        .preview(address: "https://home.example.com/mcp", alias: "home", hasToken: true, isAdding: true)
    )
}

#Preview("Add a source — refused") {
    PreviewScene.addSkill(
        .preview(
            kind: .space,
            space: "example/search-tool",
            failure: "Failed to discover MCP tools from 'example/search-tool': the server answered HTTP 404 Not Found."
        )
    )
}

#Preview("Add a source — refresh a server") {
    PreviewScene.addSkill(.preview(refreshing: "hass"))
}

// App 1.0 to 1.3.0 takes Spaces only.
#Preview("Add a source — an older app") {
    PreviewScene.addSkill(.preview(), takesServers: false)
}

#Preview("Home Assistant guide") {
    NavigationHost {
        Form {
            HomeAssistantGuide(isExpanded: true) {}
        }
        .formStyle(.grouped)
    }
    .preview()
}

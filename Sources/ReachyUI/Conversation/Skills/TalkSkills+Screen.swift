import ReachyKit

/// What the screen asks. Nothing here changes the state.
extension TalkSkills {
    func isOn(_ tool: String) -> Bool {
        guard let access else { return false }
        return waiting[Choice(profile: access.profile, tool: tool)] ?? sentOrSettled(tool, in: access)
    }

    var isEditable: Bool {
        access?.isEditable == true
    }

    /// Whether a switch takes a tap. One that is on its way does not stop the next.
    var canToggle: Bool {
        guard isEditable, checking == nil else { return false }
        guard let writing else { return true }
        if case .save = writing.write {
            return true
        }
        return false
    }

    /// Whether the sources or the defaults can change: only while nothing else does.
    var canChangeSources: Bool {
        writing == nil && checking == nil && waiting.isEmpty && sources?.isEditable == true
    }

    var canReset: Bool {
        writing == nil && checking == nil && waiting.isEmpty && isEditable && access?.isCustomized == true
    }

    /// The install or the removal that runs now.
    var changingSource: Write? {
        switch checking ?? writing?.write {
        case let write? where write.isOfSource: write
        default: nil
        }
    }

    /// What the robot has, or will have when the save that runs now is done.
    func sentOrSettled(_ tool: String, in access: ConversationToolAccess) -> Bool {
        if case let .save(profile, changes)? = writing?.write, profile == access.profile, let sent = changes[tool] {
            return sent
        }
        return access.enabled.contains(tool)
    }
}

extension TalkSkills.Write {
    var profile: String? {
        switch self {
        case let .save(profile, _), let .reset(profile): profile
        case .install, .remove: nil
        }
    }

    var isOfSource: Bool {
        profile == nil
    }

    var isRemoval: Bool {
        if case .remove = self {
            return true
        }
        return false
    }
}

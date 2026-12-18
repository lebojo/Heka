import Foundation

extension AutomationEngine {
    func info(of automation: Automation) -> AutomationInfo {
        AutomationInfo(id: automation.id, name: automation.name, enabled: automation.isEnabled, projectID: automation.projectID,
                       agent: automation.choiceID, trigger: automation.trigger.summary,
                       nextRun: nextRuns[automation.id]?.formatted(.iso8601), lastRun: store.history(of: automation.id).last.map(AutomationRunInfo.init),
                       problem: automation.progress.problem, paused: blockers[automation.id]?.reason)
    }

    func automation(from command: AutomationCommand, prompt: String?, projectID: UUID?, base: Automation?, createdBy: String? = nil) throws -> Automation {
        guard let projectID = projectID ?? base?.projectID else {
            throw WorkspaceError(message: String(localized: "Project not found. Use --project UUID, or run the command from a Heka terminal or from the folder of a project open in Heka."))
        }
        if command.refusesMode { throw AutomationCommand.skipPermissionsRefusal }
        if let base, base.skipsPermissions || AutomationCommand.isUnattended(mode: base.mode) {
            var rest = command
            rest.reference = nil
            if rest.isEnabled == false { rest.isEnabled = nil }
            if rest.skipsPermissions == false { rest.skipsPermissions = nil }
            if rest != AutomationCommand() || prompt != nil || projectID != base.projectID { throw AutomationCommand.unattendedEditRefusal }
        }
        var automation = base ?? Automation(name: command.name ?? "", projectID: projectID, prompt: prompt ?? "", trigger: .daily(hour: 3, minute: 0))
        automation.projectID = projectID
        if base == nil { automation.createdBy = createdBy }
        if let name = command.name { automation.name = name }
        if let prompt { automation.prompt = prompt }
        if let agent = command.agent {
            automation.agent = agent
            automation.genericAgent = nil
        }
        if let model = command.model { automation.model = model }
        if let effort = command.effort { automation.effort = effort }
        if let mode = command.mode { automation.mode = mode }
        if let isEnabled = command.isEnabled { automation.isEnabled = isEnabled }
        if let trigger = try command.trigger() { automation.trigger = trigger }
        if let catchesUp = command.catchesUp { automation.catchesUp = catchesUp }
        if let startsEnvironment = command.startsEnvironment { automation.startsEnvironment = startsEnvironment }
        if let skips = command.skipsPermissions {
            guard !skips else { throw AutomationCommand.skipPermissionsRefusal }
            automation.skipsPermissions = false
        }
        if command.usesWorktree == false {
            automation.workspace = .mainFolder
        } else if command.usesWorktree == true || command.branch != nil {
            var template = AutomationWorkspace.defaultBranchTemplate
            if case .newWorktree(let current) = automation.workspace { template = current }
            automation.workspace = .newWorktree(branchTemplate: command.branch ?? template)
        }
        return automation
    }

    func find(_ reference: String?, visibleProjects: [UUID]) throws -> Automation {
        guard let reference, let found = store.automation(matching: reference), visibleProjects.contains(found.projectID) else {
            throw WorkspaceError(message: String(localized: "Automation not found. Get its name or UUID with heka automation list."))
        }
        return found
    }
}

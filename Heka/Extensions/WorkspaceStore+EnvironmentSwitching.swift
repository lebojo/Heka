#if os(macOS)
import Foundation

extension WorkspaceStore {
    var visibleProjects: [Project] { projects.filter { $0.workspace == activeWorkspaceID } }

    var visibleFolders: [ProjectFolder] { folders.filter { $0.workspace == activeWorkspaceID } }


    func inActiveEnvironment(_ orphans: [DiscoveredWorktree]) -> [DiscoveredWorktree] {
        self.orphans(orphans, in: activeWorkspaceID)
    }

    func orphans(_ orphans: [DiscoveredWorktree], in workspaceID: UUID) -> [DiscoveredWorktree] {
        let executionID = executionID(of: workspaceID)
        return orphans.filter { orphan in
            guard (orphanOwners[orphan.path] ?? environmentID(forPath: orphan.path)) == executionID else { return false }
            return projects.first { $0.path == orphan.repositoryPath }.map { $0.workspace == workspaceID } ?? (workspaceID == executionID)
        }
    }

    func executionID(of workspaceID: UUID) -> UUID { executionEnvironment(workspaceID) }

    var activeExecutionID: UUID { executionID(of: activeWorkspaceID) }

    var stampedEnvironmentID: UUID? { activeExecutionID == HekaEnvironment.mainID ? nil : activeExecutionID }

    var stampedWorkspaceID: UUID? { activeWorkspaceID == activeExecutionID ? nil : activeWorkspaceID }

    var activeEnvironmentHome: URL? {
        guard activeExecutionID != HekaEnvironment.mainID else { return nil }
        return EnvironmentDisk.home(for: activeExecutionID, in: applicationDirectory)
    }

    func environmentID(forPath path: String) -> UUID? {
        routing.owner(ofHostPath: path)
    }

    @discardableResult func requireActiveEnvironment(containing path: String) throws -> UUID? {
        try requireEnvironment(activeWorkspaceID, containing: path)
    }

    @discardableResult func requireEnvironment(_ workspaceID: UUID, containing path: String) throws -> UUID? {
        let expected = executionID(of: workspaceID)
        guard let target = environmentID(forPath: path) else {
            throw WorkspaceError(message: String(localized: "This folder is inside Heka’s environments folder but outside an environment’s home, so it can’t be added."))
        }
        guard target != expected else { return expected == HekaEnvironment.mainID ? nil : expected }
        if target == HekaEnvironment.mainID {
            let name = environmentName(expected) ?? String(localized: "this environment")
            let home = (expected == activeExecutionID ? activeEnvironmentHome?.path : nil)
                ?? EnvironmentDisk.home(for: expected, in: applicationDirectory).path
            throw WorkspaceError(message: String(localized: "This folder is on This Mac. Projects of “\(name)” live in its home folder: \(home)"))
        }
        let name = environmentName(target) ?? String(localized: "another environment")
        throw WorkspaceError(message: String(localized: "This folder belongs to the environment “\(name)”. Switch to it to add this folder."))
    }

    func activeFolderID(_ id: UUID?) -> UUID? {
        folderID(id, in: activeWorkspaceID)
    }

    func folderID(_ id: UUID?, in environmentID: UUID) -> UUID? {
        existingFolderID(id).flatMap { id in folders.first { $0.id == id }?.workspace == environmentID ? id : nil }
    }

    func sameEnvironment(folderID: UUID, parentID: UUID?) -> Bool {
        guard let parentID else { return true }
        return folders.first { $0.id == folderID }?.workspace == folders.first { $0.id == parentID }?.workspace
    }

    func terminals(in workspaceID: UUID) -> [TerminalRecord] {
        projects.filter { $0.workspace == workspaceID }.flatMap(\.worktrees).flatMap(\.terminals)
    }

    func workInProgress(in workspaceID: UUID) -> [WorkInProgressGroup] {
        guard workspaceID != activeWorkspaceID else { return workInProgress }
        return WorkInProgress.groups(in: projects.filter { $0.workspace == workspaceID }, statuses: sessions.agentStatuses, agents: sessions.runningAgents)
    }

    func activeAgentCount(in environmentID: UUID) -> Int {
        let statuses = sessions.agentStatuses
        return projects.filter { $0.workspace == environmentID }.flatMap(\.worktrees).flatMap(\.terminals).filter { terminal in
            statuses[terminal.id] == .working || statuses[terminal.id] == .waitingForInput
        }.count
    }

    func switchEnvironment(to id: UUID) {
        guard id != activeWorkspaceID else { return }
        environmentViews[activeWorkspaceID] = EnvironmentView(selection: persistedSelection, collapsed: collapsed)
        activeWorkspaceID = id
        let view = environmentViews[id] ?? EnvironmentView()
        collapsed = view.collapsed
        selection = view.selection
        repairSelection()
        updateWorkInProgress()
        save()
        applyPendingReveal(afterSwitchingTo: id)
    }
}
#endif

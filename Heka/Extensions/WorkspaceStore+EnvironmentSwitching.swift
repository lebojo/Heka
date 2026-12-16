#if os(macOS)
import Foundation

extension WorkspaceStore {
    var visibleProjects: [Project] { projects.filter { $0.workspace == activeEnvironmentID } }

    var visibleFolders: [ProjectFolder] { folders.filter { $0.workspace == activeEnvironmentID } }

    var visibleOrphanWorktrees: [DiscoveredWorktree] { inActiveEnvironment(orphanWorktrees) }

    func inActiveEnvironment(_ orphans: [DiscoveredWorktree]) -> [DiscoveredWorktree] {
        orphans.filter { orphan in
            guard (orphanOwners[orphan.path] ?? environmentID(forPath: orphan.path)) == activeExecutionID else { return false }
            return projects.first { $0.path == orphan.repositoryPath }.map { $0.workspace == activeEnvironmentID } ?? (activeEnvironmentID == activeExecutionID)
        }
    }

    func executionID(of workspaceID: UUID) -> UUID { executionEnvironment(workspaceID) }

    var activeExecutionID: UUID { executionID(of: activeEnvironmentID) }

    var stampedEnvironmentID: UUID? { activeExecutionID == HekaEnvironment.mainID ? nil : activeExecutionID }

    var stampedWorkspaceID: UUID? { activeEnvironmentID == activeExecutionID ? nil : activeEnvironmentID }

    var activeEnvironmentHome: URL? {
        guard activeExecutionID != HekaEnvironment.mainID else { return nil }
        return EnvironmentDisk.home(for: activeExecutionID, in: applicationDirectory)
    }

    func environmentID(forPath path: String) -> UUID? {
        routing.owner(ofHostPath: path)
    }

    @discardableResult func requireActiveEnvironment(containing path: String) throws -> UUID? {
        try requireEnvironment(activeEnvironmentID, containing: path)
    }

    @discardableResult func requireEnvironment(_ workspaceID: UUID, containing path: String) throws -> UUID? {
        let expected = executionID(of: workspaceID)
        guard !isSSHEnvironment(expected) else {
            throw WorkspaceError(message: String(localized: "SSH hosts don’t support projects yet. Open a terminal on the host, or switch to This Mac or a container to add projects."))
        }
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
        folderID(id, in: activeEnvironmentID)
    }

    func folderID(_ id: UUID?, in environmentID: UUID) -> UUID? {
        existingFolderID(id).flatMap { id in folders.first { $0.id == id }?.workspace == environmentID ? id : nil }
    }

    func sameEnvironment(folderID: UUID, parentID: UUID?) -> Bool {
        guard let parentID else { return true }
        return folders.first { $0.id == folderID }?.workspace == folders.first { $0.id == parentID }?.workspace
    }

    func activeAgentCount(in environmentID: UUID) -> Int {
        let statuses = sessions.agentStatuses
        return projects.filter { $0.workspace == environmentID }.flatMap(\.worktrees).flatMap(\.terminals).filter { terminal in
            statuses[terminal.id] == .working || statuses[terminal.id] == .waitingForInput
        }.count
    }

    func switchEnvironment(to id: UUID) {
        guard id != activeEnvironmentID else { return }
        environmentViews[activeEnvironmentID] = EnvironmentView(selection: persistedSelection, collapsed: collapsed)
        activeEnvironmentID = id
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

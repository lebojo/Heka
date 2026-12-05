#if os(macOS)
import Foundation

extension WorkspaceStore {
    var visibleProjects: [Project] { projects.filter { $0.environment == activeEnvironmentID } }

    var visibleFolders: [ProjectFolder] { folders.filter { $0.environment == activeEnvironmentID } }

    var visibleOrphanWorktrees: [DiscoveredWorktree] { inActiveEnvironment(orphanWorktrees) }

    func inActiveEnvironment(_ orphans: [DiscoveredWorktree]) -> [DiscoveredWorktree] {
        orphans.filter { environmentID(forPath: $0.path) == activeEnvironmentID }
    }

    var stampedEnvironmentID: UUID? { activeEnvironmentID == HekaEnvironment.mainID ? nil : activeEnvironmentID }

    var activeEnvironmentHome: URL? {
        guard activeEnvironmentID != HekaEnvironment.mainID else { return nil }
        return EnvironmentDisk.home(for: activeEnvironmentID, in: applicationDirectory)
    }

    func environmentID(forPath path: String) -> UUID {
        routing.environmentID(forHostPath: path) ?? HekaEnvironment.mainID
    }

    @discardableResult func requireActiveEnvironment(containing path: String) throws -> UUID? {
        let target = environmentID(forPath: path)
        guard target != activeEnvironmentID else { return stampedEnvironmentID }
        if target == HekaEnvironment.mainID {
            let name = environmentName(activeEnvironmentID) ?? String(localized: "this environment")
            let home = activeEnvironmentHome?.path ?? ""
            throw WorkspaceError(message: String(localized: "This folder is on This Mac. Projects of “\(name)” live in its home folder: \(home)"))
        }
        let name = environmentName(target) ?? String(localized: "another environment")
        throw WorkspaceError(message: String(localized: "This folder belongs to the environment “\(name)”. Switch to it to add this folder."))
    }

    func activeFolderID(_ id: UUID?) -> UUID? {
        existingFolderID(id).flatMap { id in folders.first { $0.id == id }?.environment == activeEnvironmentID ? id : nil }
    }

    func sameEnvironment(folderID: UUID, parentID: UUID?) -> Bool {
        guard let parentID else { return true }
        return folders.first { $0.id == folderID }?.environment == folders.first { $0.id == parentID }?.environment
    }

    func activeAgentCount(in environmentID: UUID) -> Int {
        let statuses = sessions.agentStatuses
        return projects.filter { $0.environment == environmentID }.flatMap(\.worktrees).flatMap(\.terminals).filter { terminal in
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
    }
}
#endif

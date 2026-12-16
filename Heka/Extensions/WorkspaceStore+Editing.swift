import Foundation

extension WorkspaceStore: WorkspaceEditing {
    func addFolder(_ name: String, parentID: UUID?, appearance: SidebarAppearance?) async throws {
        let id = addFolder(name, parentID: parentID)
        if let appearance { setAppearance(appearance, for: id) }
    }

    func rename(_ id: UUID, to name: String, appearance: SidebarAppearance?) async throws {
        if let project = projects.first(where: { $0.worktreeGroups.contains { $0.id == id } }) {
            try requireAvailableGroupName(name, in: project.id, renaming: id)
        }
        rename(id, to: name)
        if let appearance { setAppearance(appearance, for: id) }
    }

    func openWorktree(projectID: UUID, branch: String, remote: String?, launch: AgentLaunch) async throws {
        let runtime = nativeRuntime(for: launch, on: .newWorktree, projectID: projectID)
        let context = try await createWorktree(projectID: projectID, branch: branch, remote: remote, command: runtime == nil ? launch.command(on: .newWorktree) : [])
        startNative(runtime, launch: launch, in: context)
    }

    func startWork(projectID: UUID, branch: String, remote: String?, launch: AgentLaunch, prompt: String) async throws {
        let runtime = nativeRuntime(for: launch.agent, projectID: projectID)
        let context = try await createWorktree(projectID: projectID, branch: branch, remote: remote,
                                               command: runtime == nil ? launch.command(prompt: prompt) : [])
        startNative(runtime, launch: launch, prompt: prompt, in: context)
    }

    func openWorktree(_ worktreeID: UUID, of projectID: UUID) {
        guard let worktree = projects.first(where: { $0.id == projectID })?.worktrees.first(where: { $0.id == worktreeID }) else {
            errorMessage = String(localized: "The worktree no longer exists.")
            return
        }
        do {
            if let terminal = worktree.terminals.first { selection = terminal.id }
            else { try addTerminal(projectID: projectID, worktreeID: worktreeID) }
            revealSelectedTerminal()
        } catch { errorMessage = error.localizedDescription }
    }

    func report(_ error: Error) {
        errorMessage = error.localizedDescription
    }
}

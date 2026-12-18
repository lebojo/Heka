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
        let runtime = launch.integratedAgent.flatMap { nativeRuntime(for: $0, projectID: projectID) }
        let context = try await createWorktree(projectID: projectID, branch: branch, remote: remote,
                                               command: runtime == nil ? launch.command(prompt: prompt) : [])
        startNative(runtime, launch: launch, prompt: prompt, in: context)
    }

    func openWorktree(_ worktreeID: UUID, of projectID: UUID) {
        do { try reveal(.worktree(projectID: projectID, worktreeID: worktreeID)) }
        catch { errorMessage = error.localizedDescription }
    }

    func report(_ error: Error) {
        errorMessage = error.localizedDescription
    }
}

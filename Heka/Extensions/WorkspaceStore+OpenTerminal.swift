import Foundation

extension WorkspaceStore {
    func openTerminal(projectID: UUID, worktreeID: UUID, launch: AgentLaunch) {
        do {
            _ = try addTerminal(projectID: projectID, worktreeID: worktreeID, command: launch.command(on: .newTerminal))
        }
        catch { errorMessage = error.localizedDescription }
    }

    func runAgent(prompt: String, name: String, projectID: UUID, worktreeID: UUID, launch: AgentLaunch) {
        do {
            let environmentID = projects.first(where: { $0.id == projectID })?.environment ?? HekaEnvironment.mainID
            let isOnThisMac = environmentID == HekaEnvironment.mainID
            guard isOnThisMac, let runtime = sessions.nativeRuntime(for: launch.agent) else {
                _ = try addTerminal(projectID: projectID, worktreeID: worktreeID, name: name, command: launch.command(prompt: prompt))
                return
            }
            let context = try addTerminal(projectID: projectID, worktreeID: worktreeID, name: name)
            guard let session = sessions.session(context.terminal.id) else { return }
            Task {
                do { try await session.startNative(runtime, agent: launch.agent, prompt: prompt) }
                catch { errorMessage = error.localizedDescription }
            }
        }
        catch { errorMessage = error.localizedDescription }
    }
}

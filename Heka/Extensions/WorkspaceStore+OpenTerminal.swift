import Foundation

extension WorkspaceStore {
    func openTerminal(projectID: UUID, worktreeID: UUID, launch: AgentLaunch) {
        do {
            let runtime = nativeRuntime(for: launch, on: .newTerminal, projectID: projectID)
            let context = try addTerminal(projectID: projectID, worktreeID: worktreeID, command: runtime == nil ? launch.command(on: .newTerminal) : [])
            startNative(runtime, launch: launch, in: context)
        }
        catch { errorMessage = error.localizedDescription }
    }

    func openTerminalInSelectedWorktree(launch: AgentLaunch) {
        guard let current = selectedContext else { return }
        openTerminal(projectID: current.project.id, worktreeID: current.worktree.id, launch: launch)
    }

    func splitSelectedTerminal(_ axis: SplitAxis, launch: AgentLaunch) {
        guard let current = selectedContext else { return }
        let runtime = nativeRuntime(for: launch, on: .newTerminal, projectID: current.project.id)
        do {
            let added = try splitTerminal(current.terminal.id, axis: axis, command: runtime == nil ? launch.command(on: .newTerminal) : [])
            startNative(runtime, launch: launch, in: added)
        }
        catch { errorMessage = error.localizedDescription }
    }

    func runAgent(prompt: String, name: String, projectID: UUID, worktreeID: UUID, launch: AgentLaunch) {
        do {
            let runtime = launch.integratedAgent.flatMap { nativeRuntime(for: $0, projectID: projectID) }
            let context = try addTerminal(projectID: projectID, worktreeID: worktreeID, name: name, command: runtime == nil ? launch.command(prompt: prompt) : [])
            startNative(runtime, launch: launch, prompt: prompt, in: context)
        }
        catch { errorMessage = error.localizedDescription }
    }

    @discardableResult func startAgent(prompt: String, name: String, projectID: UUID, worktreeID: UUID, launch: AgentLaunch,
                                       select: Bool = true) async throws -> TerminalContext {
        let runtime = launch.integratedAgent.flatMap { nativeRuntime(for: $0, projectID: projectID) }
        let context = try addTerminal(projectID: projectID, worktreeID: worktreeID, name: name,
                                      command: runtime == nil ? launch.command(prompt: prompt) : [], select: select)
        guard let runtime else { return context }
        guard let session = sessions.session(context.terminal.id) else {
            closeTerminal(context.terminal.id)
            throw WorkspaceError(message: String(localized: "The terminal couldn’t be started, so nothing was sent."))
        }
        do { try await session.startNative(runtime, agent: launch.agent, prompt: prompt, skippingPermissions: launch.skipsPermissions) }
        catch {
            closeTerminal(context.terminal.id)
            throw error
        }
        return context
    }

    func nativeRuntime(for launch: AgentLaunch, on trigger: AgentLaunch.Trigger, projectID: UUID) -> (any AgentRuntime)? {
        guard launch.launches(on: trigger), let agent = launch.integratedAgent else { return nil }
        return nativeRuntime(for: agent, projectID: projectID)
    }

    func startNative(_ runtime: (any AgentRuntime)?, launch: AgentLaunch, prompt: String? = nil, in context: TerminalContext) {
        guard let runtime, launch.integratedAgent != nil, let session = sessions.session(context.terminal.id) else { return }
        Task {
            do { try await session.startNative(runtime, agent: launch.agent, prompt: prompt, skippingPermissions: launch.skipsPermissions) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    func nativeRuntime(for agent: ConversationAgent, projectID: UUID) -> (any AgentRuntime)? {
        sessions.nativeRuntime(for: agent, in: projects.first(where: { $0.id == projectID })?.environment ?? HekaEnvironment.mainID)
    }
}

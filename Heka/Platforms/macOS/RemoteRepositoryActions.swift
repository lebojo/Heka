import Foundation

@MainActor struct RemoteRepositoryActions {
    let store: WorkspaceStore
    let settings: SettingsStore
    let installedAgents: InstalledAgents?
    let queues: GitActionQueues

    func perform(_ action: GitAction, terminal: UUID) async throws {
        let local = try await localGit(terminal)
        try RemoteActionPolicy.validate(action, against: local)
        let root = local.root
        try await queues.queue(at: root).performReporting(action) { try await InspectorService.perform(action, at: root) }
    }

    func cancel(terminal: UUID) async throws {
        queues.queue(at: try await localGit(terminal, changesIn: []).root).cancel()
    }

    func reply(_ body: String, to threadID: String, terminal: UUID) async throws {
        try RemoteActionPolicy.validateReply(body, thread: threadID)
        let (local, remote) = try await remoteSnapshot(terminal)
        guard let thread = remote.reviewThreads?.first(where: { $0.id == threadID }) else {
            throw RemoteError(message: String(localized: "This review thread no longer exists. The list will refresh."))
        }
        try await ReviewService.reply(body, to: thread, in: remote, at: local.root)
    }

    func draftReply(_ prompt: String, terminal: UUID) async throws -> String {
        try RemoteActionPolicy.validatePrompt(prompt)
        let root = try await InspectorService.root(at: context(terminal).worktree.path)
        return try await ReviewService.draft(prompt, agent: settings.agentLaunch.agent, at: root)
    }

    func run(_ action: RemoteAgentAction, terminal: UUID) async throws -> UUID {
        try RemoteActionPolicy.validate(action)
        let context = try context(terminal)
        let (request, name) = try await agentRequest(action, terminal: terminal)
        let started = try store.startAgent(prompt: request.prompt(from: settings.prompts), name: name, projectID: context.project.id,
                                           worktreeID: context.worktree.id, launch: request.launch(from: settings.agentLaunch), select: false)
        return started.terminal.id
    }

    private func agentRequest(_ action: RemoteAgentAction, terminal: UUID) async throws -> (AgentRequest, String) {
        switch action {
        case .commit:
            return (.commit, String(localized: "Commits"))
        case .changeRequest(let baseBranch):
            let local = try await localGit(terminal, changesIn: [])
            let name = local.webAddress?.hosting == .gitlab ? String(localized: "Merge Request") : String(localized: "Pull Request")
            return (.changeRequest(baseBranch: baseBranch), name)
        case .reviewFix(let ids, let agent):
            if let agent, installedAgents?.agents.contains(agent) != true {
                throw RemoteError(message: String(localized: "\(agent.title) isn’t installed on the Mac."))
            }
            let (_, remote) = try await remoteSnapshot(terminal)
            let threads = ids.compactMap { id in remote.reviewThreads?.first { $0.id == id } }
            guard threads.count == ids.count else {
                throw RemoteError(message: String(localized: "Some review threads no longer exist. The list will refresh."))
            }
            let draft = ReviewFixDraft(threads: threads, template: settings.prompts.reviewFix, agent: agent ?? settings.agentLaunch.agent)
            return (.reviewFix(prompt: draft.prompt, agent: draft.agent), String(localized: "Review Fixes"))
        }
    }

    private func remoteSnapshot(_ terminal: UUID) async throws -> (LocalGitSnapshot, RemoteSnapshot) {
        let local = try await localGit(terminal, changesIn: [])
        return (local, try await InspectorService.remote(for: local))
    }

    private func localGit(_ terminal: UUID, changesIn paths: [String]? = nil) async throws -> LocalGitSnapshot {
        try await InspectorService.localGit(at: context(terminal).worktree.path, changesIn: paths)
    }

    private func context(_ id: UUID) throws -> TerminalContext {
        guard let context = store.context(for: id) else { throw RemoteError(message: String(localized: "This terminal no longer exists on the Mac.")) }
        return context
    }
}

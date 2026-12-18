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
        let agent = settings.agentLaunch.draftingAgent(among: installedAgents?.host.agents ?? [])
        let account = try store.sessions.launchAccount(for: agent, in: HekaEnvironment.mainID)
        return try await ReviewService.draft(prompt, agent: agent, accountDirectory: account, at: root)
    }

    func fixOptions(threads ids: [String], terminal: UUID) async throws -> RemoteFixOptions {
        try RemoteActionPolicy.validateThreads(ids)
        let (_, remote) = try await remoteSnapshot(terminal)
        let threads = ids.compactMap { id in remote.reviewThreads?.first { $0.id == id } }
        guard threads.count == ids.count else {
            throw RemoteError(message: String(localized: "Some review threads no longer exist. The list will refresh."))
        }
        let launch = settings.agentLaunch
        let draft = ReviewFixDraft(threads: threads, template: settings.prompts.reviewFix, launch: launch)
        return RemoteFixOptions(prompt: draft.prompt, launch: launch, choices: choices)
    }

    func run(_ action: RemoteAgentAction, terminal: UUID) async throws -> UUID {
        try RemoteActionPolicy.validate(action)
        let context = try context(terminal)
        let (request, name) = try await agentRequest(action, terminal: terminal)
        let launch = try installed(request.launch(from: settings.agentLaunch))
        let started = try await store.startAgent(prompt: request.prompt(from: settings.prompts), name: name, projectID: context.project.id,
                                                 worktreeID: context.worktree.id, launch: launch, select: false)
        return started.terminal.id
    }

    private var choices: AgentChoices {
        guard let installedAgents else { return .integratedOnly }
        return AgentChoices(integrated: installedAgents.host.agents.isEmpty ? ConversationAgent.allCases : installedAgents.host.agents,
                            generic: installedAgents.host.generic.filter(\.acceptsPrompt))
    }

    private func installed(_ launch: AgentLaunch) throws -> AgentLaunch {
        if let generic = launch.generic {
            guard installedAgents?.host.generic.contains(where: { $0.id == generic.id }) == true else {
                throw RemoteError(message: String(localized: "\(generic.name) isn’t installed on the Mac."))
            }
            guard generic.acceptsPrompt else {
                throw RemoteError(message: String(localized: "\(generic.name) can’t take a prompt as an argument, so the Mac can’t start it with this request."))
            }
        } else if let installed = installedAgents?.host.agents, !installed.isEmpty, !installed.contains(launch.agent) {
            throw RemoteError(message: String(localized: "\(launch.agent.title) isn’t installed on the Mac."))
        }
        return launch
    }

    private func launch(choosing id: String?) throws -> AgentLaunch {
        var launch = settings.agentLaunch
        guard let id else { return launch }
        let choices = choices
        if ConversationAgent(rawValue: id) != nil || choices.generic.contains(where: { $0.id == id }) {
            launch.choose(id, among: choices.generic)
            return launch
        }
        if let known = AgentCatalog.definition(id: id) ?? settings.customAgents.first(where: { $0.id == id }) {
            throw RemoteError(message: known.acceptsPrompt ? String(localized: "\(known.name) isn’t installed on the Mac.")
                                                           : String(localized: "\(known.name) can’t take a prompt as an argument, so the Mac can’t start it with this request."))
        }
        throw RemoteError(message: String(localized: "The Mac doesn’t know the agent “\(id.prefix(GenericAgent.maximumIDLength))”."))
    }

    private func agentRequest(_ action: RemoteAgentAction, terminal: UUID) async throws -> (AgentRequest, String) {
        switch action {
        case .commit:
            return (.commit, String(localized: "Commits"))
        case .changeRequest(let baseBranch):
            let local = try await localGit(terminal, changesIn: [])
            let name = local.webAddress?.hosting == .gitlab ? String(localized: "Merge Request") : String(localized: "Pull Request")
            return (.changeRequest(baseBranch: baseBranch), name)
        case .reviewFix(let prompt, let agent):
            return (.reviewFix(prompt: prompt, launch: try launch(choosing: agent)), String(localized: "Review Fixes"))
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

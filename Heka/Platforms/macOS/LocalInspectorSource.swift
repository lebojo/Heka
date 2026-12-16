import Foundation
import AppKit

@MainActor struct LocalInspectorSource: InspectorSource {
    let store: WorkspaceStore
    let settings: SettingsStore
    let installedAgents: InstalledAgents
    let gitActionQueues: GitActionQueues?

    var canOpenLocalFiles: Bool { true }
    var canWriteRepository: Bool { true }
    var canEditFiles: Bool { true }
    var agentChoices: AgentChoices {
        AgentChoices(integrated: installedAgents.agents.isEmpty ? ConversationAgent.allCases : installedAgents.agents, generic: installedAgents.generic)
    }
    func openLocalFile(_ url: URL) { NSWorkspace.shared.open(url) }
    func revealLocalFile(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func children(at url: URL) async throws -> ExplorerListing { ExplorerListing(entries: try await InspectorService.children(at: url)) }
    func textFile(_ url: URL) async throws -> String { try await InspectorService.textFile(url) }
    func textContent(_ url: URL) async throws -> TextContent { try await InspectorService.textContent(url) }
    func richPreview(_ url: URL) async throws -> RichFilePreview? { try await RichPreviewService.preview(of: url) }
    func editableTextContent(_ url: URL) async throws -> TextContent {
        try await InspectorService.textContent(url, limit: InspectorService.editableLimit)
    }
    func fileChanges(_ url: URL) async -> AsyncStream<Void> {
        FileEvents.changes(in: [url.deletingLastPathComponent().path], latency: .seconds(1))
    }
    func supportsCodeNavigation(at url: URL) -> Bool { store.environmentID(forPath: url.path) == HekaEnvironment.mainID }
    func writeTextFile(_ text: String, to url: URL, replacing expected: String?) async throws {
        try await InspectorService.writeTextFile(text, to: url, replacing: expected)
    }
    func localGit(at path: String) async throws -> LocalGitSnapshot { try await InspectorService.localGit(at: path) }
    func remote(_ snapshot: LocalGitSnapshot) async throws -> RemoteSnapshot {
        try await InspectorService.remote(for: snapshot)
    }
    func diff(_ change: GitChange, in scope: GitChangeScope, at root: String) async throws -> GitDiff {
        switch scope {
        case .staged: try await InspectorService.diff(change, at: root, including: [.staged])
        case .unstaged: try await InspectorService.diff(change, at: root, including: [.unstaged])
        case .branch(let base): try await InspectorService.comparisonDiff(change, base: base, at: root)
        }
    }
    func branches(at root: String) async throws -> GitBranchList { try await InspectorService.branches(at: root) }
    func comparison(with base: ComparisonBranch, at root: String) async throws -> BranchComparison {
        try await InspectorService.comparison(with: base, at: root)
    }
    func conversations(at path: String, fresh: Bool) async throws -> [AgentConversation] {
        store.sessions.markingNativeSessions(await ConversationIndex.load(at: path, fresh: fresh))
    }
    func repositoryChanges(at path: String) async -> AsyncStream<Void> { await FileEvents.repositoryChanges(at: path) }
    func conversationChanges() async -> AsyncStream<Void> {
        FileEvents.changes(in: ConversationIndex.watchedDirectories, latency: .seconds(1), every: .seconds(15))
    }
    func resume(_ conversation: AgentConversation, context: TerminalContext) async throws {
        let available = await ConversationIndex.load(at: context.worktree.path, fresh: true)
        guard let actual = available.first(where: { $0.id == conversation.id }), !actual.isRunning else {
            throw WorkspaceError(message: String(localized: "This conversation is no longer available or is already open."))
        }
        try store.resume(actual, projectID: context.project.id, worktreeID: context.worktree.id)
    }
    func perform(_ action: GitAction, at root: String) async throws { try await InspectorService.perform(action, at: root) }
    func runAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree) {
        store.runAgent(prompt: request.prompt(from: settings.prompts), name: name, projectID: worktree.projectID, worktreeID: worktree.worktreeID,
                       launch: request.launch(from: settings.agentLaunch))
    }
    func reply(_ body: String, to thread: ReviewThread, in remote: RemoteSnapshot, at root: String) async throws {
        try await ReviewService.reply(body, to: thread, in: remote, at: root)
    }
    func draftReply(_ prompt: String, at root: String) async throws -> String {
        try await ReviewService.draft(prompt, agent: settings.agentLaunch.draftingAgent(among: installedAgents.agents), at: root)
    }
    func failingLog(of check: FailedCheck, in remote: RemoteSnapshot, at root: String) async throws -> String {
        try await ReviewService.failingLog(of: check, in: remote.repository, at: root)
    }
    func runningAgent(in worktree: InspectedWorktree) -> RunningAgent? {
        guard let id = store.persistedSelection, let context = store.context(for: id), context.worktree.id == worktree.worktreeID,
              let session = store.sessions.session(id), session.hostsLiveAgent else { return nil }
        return RunningAgent(terminalID: id, terminalName: context.terminal.name, agent: session.native.map { .integrated($0.agent) } ?? session.terminalAgent,
                            isNative: session.isNative, isBusy: !(session.agentStatus?.acceptsCommands ?? true))
    }
    func send(_ prompt: String, to agent: RunningAgent) async throws {
        guard let session = store.sessions.session(agent.terminalID), session.hostsLiveAgent else {
            throw WorkspaceError(message: String(localized: "\(agent.title) is no longer running in “\(agent.terminalName)”. Send to a new terminal instead."))
        }
        try session.ensureAgentCanReceiveText()
        if session.native != nil {
            try await session.sendMessage(prompt)
        } else {
            try await session.type(prompt, submitting: false, from: .local)
            try session.ensureAgentCanReceiveText()
            try await session.press([.enter], from: .local)
        }
    }
    func startAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree) async throws {
        try await store.startAgent(prompt: request.prompt(from: settings.prompts), name: name, projectID: worktree.projectID,
                                   worktreeID: worktree.worktreeID, launch: request.launch(from: settings.agentLaunch))
    }
}

private extension TerminalSession {
    var hostsLiveAgent: Bool { !hasExited && (agent != nil || genericAgent != nil || native != nil) }
}

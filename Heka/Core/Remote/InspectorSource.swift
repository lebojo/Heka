import Foundation

@MainActor protocol InspectorSource: Sendable {
    var canOpenLocalFiles: Bool { get }
    var canWriteRepository: Bool { get }
    var repositoryWriteNotice: String? { get }
    var canReplyToReviews: Bool { get }
    var canDraftReplies: Bool { get }
    var canRunAgents: Bool { get }
    var isRunningAgent: Bool { get }
    var canEditFiles: Bool { get }
    var gitActionQueues: GitActionQueues? { get }
    func openLocalFile(_ url: URL)
    func revealLocalFile(_ url: URL)
    func children(at url: URL) async throws -> ExplorerListing
    func textFile(_ url: URL) async throws -> String
    func textContent(_ url: URL) async throws -> TextContent
    func richPreview(_ url: URL) async throws -> RichFilePreview?
    func editableTextContent(_ url: URL) async throws -> TextContent
    func supportsCodeNavigation(at url: URL) -> Bool
    func writeTextFile(_ text: String, to url: URL, replacing expected: String?) async throws
    func localGit(at path: String) async throws -> LocalGitSnapshot
    func remote(_ snapshot: LocalGitSnapshot) async throws -> RemoteSnapshot
    func diff(_ change: GitChange, in scope: GitChangeScope, at root: String) async throws -> GitDiff
    func branches(at root: String) async throws -> GitBranchList
    func comparison(with base: ComparisonBranch, at root: String) async throws -> BranchComparison
    func conversations(at path: String, fresh: Bool) async throws -> [AgentConversation]
    var feedScope: String { get }
    func repositoryChanges(at path: String) async -> AsyncStream<Void>
    func conversationChanges() async -> AsyncStream<Void>
    func resume(_ conversation: AgentConversation, context: TerminalContext) async throws
    func perform(_ action: GitAction, at root: String) async throws
    func runAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree)
    var agentChoices: AgentChoices { get }
    func prepareReviewFix(for threads: [ReviewThread]) async throws -> ReviewFixDraft
    func reply(_ body: String, to thread: ReviewThread, in remote: RemoteSnapshot, at root: String) async throws
    func draftReply(_ prompt: String, at root: String) async throws -> String
    func failingLog(of check: FailedCheck, in remote: RemoteSnapshot, at root: String) async throws -> String
    func runningAgent(in worktree: InspectedWorktree) -> RunningAgent?
    func send(_ prompt: String, to agent: RunningAgent) async throws
    func startAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree) async throws
}

extension InspectorSource {
    func load(_ previews: InspectorPreviews) async {
        if canEditFiles {
            await previews.load(richPreview: { try await richPreview($0) }, readFile: { try await textContent($0) },
                                readEditable: { try await editableTextContent($0) }, readDiff: { try await diff($0, in: $1, at: $2) })
        } else {
            await previews.load(richPreview: { try await richPreview($0) }, readFile: { try await textContent($0) },
                                readDiff: { try await diff($0, in: $1, at: $2) })
        }
    }

    var feedScope: String { "local" }
    var canOpenLocalFiles: Bool { false }
    func openLocalFile(_ url: URL) {}
    func revealLocalFile(_ url: URL) {}
    var canWriteRepository: Bool { false }
    var repositoryWriteNotice: String? { nil }
    var canReplyToReviews: Bool { canWriteRepository }
    var canDraftReplies: Bool { canWriteRepository }
    var canRunAgents: Bool { canWriteRepository }
    var isRunningAgent: Bool { false }
    var agentChoices: AgentChoices { .integratedOnly }
    func prepareReviewFix(for threads: [ReviewThread]) async throws -> ReviewFixDraft { throw CocoaError(.featureUnsupported) }
    var canEditFiles: Bool { false }
    func textContent(_ url: URL) async throws -> TextContent { TextContent(text: try await textFile(url), isTruncated: false) }
    func richPreview(_ url: URL) async throws -> RichFilePreview? {
        RichPreviewService.kind(forPathExtension: url.pathExtension).flatMap { [.image, .pdf].contains($0) ? $0 : nil }.map { RichFilePreview(url: url, kind: $0, stamp: RichFilePreview.Stamp(byteCount: 0, modified: nil)) }
    }
    func editableTextContent(_ url: URL) async throws -> TextContent { try await textContent(url) }
    func supportsCodeNavigation(at url: URL) -> Bool { false }
    func writeTextFile(_ text: String, to url: URL, replacing expected: String?) async throws { throw CocoaError(.featureUnsupported) }
    var gitActionQueues: GitActionQueues? { nil }
    func perform(_ action: GitAction, at root: String) async throws { throw CocoaError(.featureUnsupported) }
    func runAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree) {}
    func reply(_ body: String, to thread: ReviewThread, in remote: RemoteSnapshot, at root: String) async throws { throw CocoaError(.featureUnsupported) }
    func draftReply(_ prompt: String, at root: String) async throws -> String { throw CocoaError(.featureUnsupported) }
    func failingLog(of check: FailedCheck, in remote: RemoteSnapshot, at root: String) async throws -> String { throw CocoaError(.featureUnsupported) }
    func runningAgent(in worktree: InspectedWorktree) -> RunningAgent? { nil }
    func send(_ prompt: String, to agent: RunningAgent) async throws { throw CocoaError(.featureUnsupported) }
    func startAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree) async throws { throw CocoaError(.featureUnsupported) }
}

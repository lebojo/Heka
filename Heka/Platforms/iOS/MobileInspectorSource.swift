import Foundation

@MainActor struct MobileInspectorSource: InspectorSource {
    let hostID: UUID?
    let worktree: UUID
    let store: MobileWorkspaceStore

    var feedScope: String { "\(hostID?.uuidString ?? "-")/\(worktree)" }

    var canWriteRepository: Bool { capabilities.contains(.gitActions) }
    var canReplyToReviews: Bool { capabilities.contains(.reviewReplies) }
    var canDraftReplies: Bool { capabilities.contains(.replyDrafts) }
    var canRunAgents: Bool { capabilities.isSuperset(of: [.agentActions, .agentChoices]) }
    var isRunningAgent: Bool { store.isRunningAgentAction }

    var repositoryWriteNotice: String? {
        guard let session = store.session, session.hasSnapshot else { return nil }
        if session.isReadOnly {
            return String(localized: "The Mac is read-only, so it refuses staging, committing, pushing and replying from this device.")
        }
        if !session.capabilities.contains(.gitActions) {
            return String(localized: "This Mac runs a version of Heka that can’t stage, commit, push or reply from this device. Update Heka on the Mac to use these actions.")
        }
        return nil
    }

    private var capabilities: RemoteCapabilities {
        guard let session = store.session, !session.isReadOnly else { return [] }
        return session.capabilities
    }

    private static let unknownResult = String(localized: "The connection to the Mac was lost while this action ran, so its result is unknown. The Git state refreshes when the connection returns.")

    private func terminal() throws -> UUID {
        guard store.wantsConnection, store.selectedHostID == hostID, let context = store.context, context.worktree.id == worktree else {
            throw RemoteError(message: String(localized: "The Mac is disconnected."))
        }
        return context.terminal.id
    }

    private func request<Value: Decodable & Sendable>(_ request: (UUID) -> RemoteRequest) async throws -> Value {
        let terminal = try terminal()
        return try await RemoteChannel.call(request(terminal).scoped(to: store.activeEnvironmentID), route: try store.requiredRoute(),
                                           key: try await store.requiredPairingKey())
    }

    private func keyedCall<Value: Decodable & Sendable>(key: UUID = UUID(), _ request: (UUID, UUID) -> RemoteRequest) async throws -> Value {
        let terminal = try terminal()
        let call = request(terminal, key).scoped(to: store.activeEnvironmentID)
        let route = try store.requiredRoute()
        let key = try await store.requiredPairingKey()
        do { return try await RemoteChannel.call(call, route: route, key: key) }
        catch let error as RemoteError where error.isReportedByMac { throw error }
        catch {
            guard !Task.isCancelled, !(error is CancellationError) else { throw CancellationError() }
            throw RemoteError(message: Self.unknownResult + " (" + error.localizedDescription + ")")
        }
    }

    func perform(_ action: GitAction, at root: String) async throws {
        let key = UUID()
        let _: Bool = try await withTaskCancellationHandler {
            try await keyedCall(key: key) { .gitAction(terminal: $0, key: $1, action: action) }
        } onCancel: {
            Task { @MainActor in let _: Bool? = try? await request { .cancelGitActions(terminal: $0, key: key) } }
        }
    }

    func runAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree) {
        switch request {
        case .commit: launch(.commit)
        case .changeRequest(let baseBranch): launch(.changeRequest(baseBranch: baseBranch))
        case .reviewFix: break
        }
    }

    var agentChoices: AgentChoices { store.fixChoices }

    func prepareReviewFix(for threads: [ReviewThread]) async throws -> ReviewFixDraft {
        let options: RemoteFixOptions = try await request { .fixOptions(terminal: $0, threads: threads.map(\.id)) }
        store.fixChoices = options.choices
        return ReviewFixDraft(prompt: options.prompt, launch: options.launch, count: threads.count)
    }

    func startAgent(_ request: AgentRequest, name: String, in worktree: InspectedWorktree) async throws {
        guard case .reviewFix(let prompt, let launch) = request else { throw CocoaError(.featureUnsupported) }
        let terminal: UUID = try await keyedCall { .agentAction(terminal: $0, key: $1, action: .reviewFix(prompt: prompt, agent: launch.choiceID)) }
        store.selection = terminal
    }

    func reply(_ body: String, to thread: ReviewThread, in remote: RemoteSnapshot, at root: String) async throws {
        let _: Bool = try await keyedCall { .replyToReview(terminal: $0, key: $1, thread: thread.id, body: body) }
    }

    func draftReply(_ prompt: String, at root: String) async throws -> String {
        try await request { .draftReply(terminal: $0, prompt: prompt) }
    }

    private func launch(_ action: RemoteAgentAction) {
        guard !store.isRunningAgentAction else { return }
        store.isRunningAgentAction = true
        store.actionError = nil
        Task {
            defer { store.isRunningAgentAction = false }
            do {
                let terminal: UUID = try await keyedCall { .agentAction(terminal: $0, key: $1, action: action) }
                store.selection = terminal
            } catch is CancellationError {
            } catch { store.actionError = error.localizedDescription }
        }
    }

    func children(at url: URL) async throws -> ExplorerListing {
        try await request { .children(terminal: $0, path: url.path) }
    }
    func textFile(_ url: URL) async throws -> String {
        try await request { .text(terminal: $0, path: url.path) }
    }
    func localGit(at path: String) async throws -> LocalGitSnapshot {
        try await request { .git(terminal: $0) }
    }
    func remote(_ snapshot: LocalGitSnapshot) async throws -> RemoteSnapshot {
        try await request { .github(terminal: $0) }
    }
    func diff(_ change: GitChange, in scope: GitChangeScope, at root: String) async throws -> GitDiff {
        let value: RemoteDiff = switch scope {
        case .staged: try await request { .diff(terminal: $0, change: change, including: [.staged]) }
        case .unstaged: try await request { .diff(terminal: $0, change: change, including: [.unstaged]) }
        case .branch(let base): try await request { .comparisonDiff(terminal: $0, base: base, change: change) }
        }
        return value.diff
    }
    func branches(at root: String) async throws -> GitBranchList {
        try await request { .branches(terminal: $0) }
    }
    func comparison(with base: ComparisonBranch, at root: String) async throws -> BranchComparison {
        try await request { .comparison(terminal: $0, base: base) }
    }
    func conversations(at path: String, fresh: Bool) async throws -> [AgentConversation] {
        try await request { .conversations(terminal: $0, fresh: fresh) }
    }
    func resume(_ conversation: AgentConversation, context: TerminalContext) async throws {
        let id: UUID = try await request { .resume(terminal: $0, conversation: conversation) }
        store.selection = id
    }
    func repositoryChanges(at path: String) async -> AsyncStream<Void> {
        changes { [store] in (store.repositoryRevision, store.isConnected) }
    }
    func conversationChanges() async -> AsyncStream<Void> {
        changes { [store] in (store.conversationRevision, store.isConnected) }
    }

    private func changes(_ revision: @escaping @MainActor () -> (Int, Bool)) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task { @MainActor in
                var last: (Int, Bool)?
                while !Task.isCancelled {
                    let (changed, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
                    let value = withObservationTracking(revision) { signal.yield() }
                    if value.1, last.map({ $0 != value }) ?? true { continuation.yield() }
                    last = value
                    for await _ in changed { break }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

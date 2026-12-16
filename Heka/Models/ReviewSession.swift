import Foundation
import Observation

@MainActor @Observable final class ReviewSession {
    typealias Compose = @MainActor () async throws -> String
    typealias Send = @MainActor (String) async throws -> Void
    typealias FetchLog = @MainActor (FailedCheck) async throws -> String

    private struct Operation {
        let token: UUID
        let task: Task<Void, Never>
    }

    var selection: Set<String> = []
    var expanded: Set<String> = []
    var fix: ReviewFixDraft?
    var checkFix: ReviewFixDraft?
    private(set) var drafts: [String: String] = [:]
    private(set) var phases: [String: ReviewReplyPhase] = [:]
    private(set) var errors: [String: String] = [:]
    @ObservationIgnored private var operations: [String: Operation] = [:]
    @ObservationIgnored private var logFetch: Operation?

    subscript(draft id: String) -> String {
        get { drafts[id, default: ""] }
        set { drafts[id] = newValue.isEmpty ? nil : newValue }
    }

    func canPost(to id: String) -> Bool {
        phases[id] == nil && !reply(to: id).isEmpty
    }

    func selectsAll(of threads: [ReviewThread]) -> Bool {
        let open = threads.filter { !$0.isResolved }
        return !open.isEmpty && open.allSatisfy { selection.contains($0.id) }
    }

    func toggleSelection(of threads: [ReviewThread]) {
        if selectsAll(of: threads) {
            selection.removeAll()
        } else {
            selection.formUnion(threads.lazy.filter { !$0.isResolved }.map(\.id))
        }
    }

    func fixChecks(_ checks: [FailedCheck], template: String, agent: ConversationAgent, fetch: @escaping FetchLog) {
        guard !checks.isEmpty else { return }
        closeCheckFix()
        checkFix = ReviewFixDraft(checks: checks, agent: agent)
        let token = UUID()
        let task = Task { [weak self] in
            var logs: [String: String] = [:]
            var failures: [String: String] = [:]
            for (index, check) in checks.enumerated() {
                if let reason = check.logUnavailableReason {
                    failures[check.id] = reason
                } else if index >= CheckLog.fetchedChecks {
                    failures[check.id] = String(localized: "Heka fetches the logs of the first \(CheckLog.fetchedChecks) checks only.")
                } else if Task.isCancelled {
                    failures[check.id] = String(localized: "You stopped the download of the logs.")
                } else {
                    do { logs[check.id] = try await fetch(check) }
                    catch is CancellationError { failures[check.id] = String(localized: "You stopped the download of the logs.") }
                    catch { failures[check.id] = error.localizedDescription }
                }
            }
            guard let self, self.logFetch?.token == token else { return }
            self.logFetch = nil
            self.checkFix?.prompt = ReviewPrompt.checks(checks, logs: logs, failures: failures, template: template)
            self.checkFix?.notices = checks.compactMap { check in failures[check.id].map { check.name + ": " + $0 } }
            self.checkFix?.isPreparing = false
        }
        logFetch = Operation(token: token, task: task)
    }

    func stopFetchingLogs() {
        logFetch?.task.cancel()
    }

    func closeCheckFix() {
        logFetch?.task.cancel()
        logFetch = nil
        checkFix = nil
    }

    func draftReply(to id: String, compose: @escaping Compose) {
        start(.drafting, for: id) { [weak self] in
            let text = try await compose()
            try Task.checkCancellation()
            self?.drafts[id] = text
        }
    }

    func postReply(to id: String, send: @escaping Send) {
        let body = reply(to: id)
        guard !body.isEmpty else { return }
        start(.posting, for: id) { [weak self] in
            try await send(body)
            self?.drafts[id] = nil
        }
    }

    func stopDrafting(_ id: String) {
        guard phases[id] == .drafting, let operation = operations.removeValue(forKey: id) else { return }
        operation.task.cancel()
        phases[id] = nil
    }

    private func reply(to id: String) -> String {
        drafts[id, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func start(_ phase: ReviewReplyPhase, for id: String, run: @escaping @MainActor () async throws -> Void) {
        guard phases[id] == nil else { return }
        let token = UUID()
        phases[id] = phase
        errors[id] = nil
        let task = Task { [weak self] in
            do {
                try await run()
                self?.finish(id, token: token)
            } catch {
                self?.finish(id, token: token, error: error)
            }
        }
        operations[id] = Operation(token: token, task: task)
    }

    private func finish(_ id: String, token: UUID, error: (any Error)? = nil) {
        guard operations[id]?.token == token else { return }
        operations[id] = nil
        phases[id] = nil
        if let error, !(error is CancellationError) { errors[id] = error.localizedDescription }
    }
}

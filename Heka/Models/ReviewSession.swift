import Foundation
import Observation

@MainActor @Observable final class ReviewSession {
    typealias Compose = @MainActor () async throws -> String
    typealias Send = @MainActor (String) async throws -> Void

    private struct Operation {
        let token: UUID
        let task: Task<Void, Never>
    }

    var selection: Set<String> = []
    var expanded: Set<String> = []
    var fix: ReviewFixDraft?
    private(set) var drafts: [String: String] = [:]
    private(set) var phases: [String: ReviewReplyPhase] = [:]
    private(set) var errors: [String: String] = [:]
    @ObservationIgnored private var operations: [String: Operation] = [:]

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

import Foundation
import Observation

actor CoordinationWriter {
    private let fileURL: URL
    private var writtenRevision: UInt64 = 0

    init(fileURL: URL) { self.fileURL = fileURL }

    func write(_ state: CoordinationState, revision: UInt64) throws {
        guard revision > writtenRevision else { return }
        try CoordinationStore.save(state, to: fileURL)
        writtenRevision = revision
    }
}

@MainActor @Observable final class CoordinationStore {
    private struct Waiter {
        let continuation: CheckedContinuation<Void, Never>
        let timer: Task<Void, Never>
    }

    static let fileName = "coordination.json"
    static let longestPoll: Duration = .seconds(5)

    private(set) var state: CoordinationState
    private(set) var attention: [UUID: Int] = [:]
    private(set) var persistenceError: String?
    private(set) var hasUnsavedChanges = false
    private(set) var loadNotice: String?
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let writer: CoordinationWriter
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var persistedRevision: UInt64 = 0
    @ObservationIgnored private var failedRevision: UInt64 = 0
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var waiters: [UUID: Waiter] = [:]

    init(directory: URL) {
        fileURL = directory.appendingPathComponent(Self.fileName)
        writer = CoordinationWriter(fileURL: fileURL)
        do {
            state = try Self.load(from: fileURL)
        } catch {
            state = CoordinationState()
            loadNotice = Self.setAside(fileURL, because: error)
        }
        attention = state.attention
    }

    nonisolated static func load(from url: URL) throws -> CoordinationState {
        guard FileManager.default.fileExists(atPath: url.path) else { return CoordinationState() }
        let state = try JSONDecoder().decode(CoordinationState.self, from: Data(contentsOf: url))
        guard state.version == 1 else {
            throw WorkspaceError(message: String(localized: "These messages and tasks come from a newer version of Heka."))
        }
        return state.sanitized()
    }

    nonisolated static func save(_ state: CoordinationState, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(state).write(to: url, options: .atomic)
    }

    private static func setAside(_ url: URL, because error: Error) -> String {
        let aside = url.deletingLastPathComponent().appendingPathComponent("coordination.unreadable.json")
        try? FileManager.default.removeItem(at: aside)
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            return String(localized: "The saved agent messages and tasks couldn’t be read, so they were reset. The original file is kept: \(aside.path)\n\(error.localizedDescription)")
        } catch {
            return String(localized: "The saved agent messages and tasks couldn’t be read: \(error.localizedDescription)")
        }
    }

    @discardableResult func mutate<Result>(_ change: (inout CoordinationState) throws -> Result) rethrows -> Result {
        let result = try change(&state)
        let counts = state.attention
        if counts != attention { attention = counts }
        save()
        wakeWaiters()
        return result
    }

    func prune(keeping existing: Set<UUID>) {
        guard !state.isEmpty, !state.knownTerminals.isSubset(of: existing) else { return }
        mutate { $0.removeTerminals(notIn: existing) }
    }

    func wait<Value>(timeout: Double, until condition: () -> Value?) async -> Value? {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while true {
            if let value = condition() { return value }
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero, !Task.isCancelled else { return nil }
            await nextChange(within: min(remaining, Self.longestPoll))
        }
    }

    func nextChange(within limit: Duration) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                guard !Task.isCancelled else { continuation.resume(); return }
                let timer = Task { [weak self] in
                    try? await Task.sleep(for: limit)
                    self?.resumeWaiter(id)
                }
                waiters[id] = Waiter(continuation: continuation, timer: timer)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resumeWaiter(id) }
        }
    }

    var waitingCount: Int { waiters.count }

    private func resumeWaiter(_ id: UUID) {
        guard let waiter = waiters.removeValue(forKey: id) else { return }
        waiter.timer.cancel()
        waiter.continuation.resume()
    }

    private func wakeWaiters() {
        for id in Array(waiters.keys) { resumeWaiter(id) }
    }

    private func save() {
        revision += 1
        hasUnsavedChanges = true
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            try? await self?.persist()
        }
    }

    func flush() async throws {
        pendingSave?.cancel()
        pendingSave = nil
        try await persist()
    }

    private func persist() async throws {
        guard hasUnsavedChanges else { return }
        let requestedRevision = revision
        do {
            try await writer.write(state, revision: requestedRevision)
            persistedRevision = max(persistedRevision, requestedRevision)
            hasUnsavedChanges = revision > persistedRevision
            if requestedRevision >= failedRevision { persistenceError = nil }
        } catch {
            guard requestedRevision > persistedRevision else { return }
            failedRevision = max(failedRevision, requestedRevision)
            persistenceError = String(localized: "Unsaved agent messages and tasks: \(error.localizedDescription)")
            throw error
        }
    }
}

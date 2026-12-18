import Foundation

@MainActor final class RemoteActionLedger {
    private struct Entry {
        let task: Task<RemoteReply, Never>
        var finished: ContinuousClock.Instant?
    }

    static let capacity = 256
    static let lifetime: Duration = .seconds(600)

    private var entries: [UUID: Entry] = [:]
    private var stopped: [UUID: ContinuousClock.Instant] = [:]
    private let now: () -> ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
    }

    var count: Int { entries.count }

    func run(key: UUID, _ operation: @escaping @MainActor () async throws -> RemoteReply) async -> RemoteReply {
        if let existing = entries[key] { return await existing.task.value }
        prune()
        let wasStopped = stopped.removeValue(forKey: key) != nil
        let task = Task { @MainActor in
            if wasStopped { return RemoteReply(error: String(localized: "The action was stopped on the Mac before it finished.")) }
            do { return try await operation() } catch { return RemoteReply(error: error.localizedDescription) }
        }
        entries[key] = Entry(task: task)
        let reply = await task.value
        entries[key]?.finished = now()
        return reply
    }

    func cancel(key: UUID) -> Bool {
        guard let entry = entries[key] else {
            if stopped.count < Self.capacity { stopped[key] = now() }
            return false
        }
        guard entry.finished == nil else { return false }
        entry.task.cancel()
        return true
    }

    private func prune() {
        let current = now()
        stopped = stopped.filter { _, instant in instant.duration(to: current) < Self.lifetime }
        entries = entries.filter { _, entry in entry.finished.map { $0.duration(to: current) < Self.lifetime } ?? true }
        guard entries.count >= Self.capacity else { return }
        let oldest = entries.compactMap { key, entry in entry.finished.map { (key, $0) } }.sorted { $0.1 < $1.1 }
        for (key, _) in oldest.prefix(entries.count - Self.capacity + 1) { entries[key] = nil }
    }
}

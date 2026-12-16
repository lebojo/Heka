import Foundation

@MainActor final class RepositoryFeed {
    static let shared = RepositoryFeed()

    private struct Watch {
        var subscribers: [UUID: AsyncStream<Void>.Continuation] = [:]
        var upstream: Task<Void, Never>?
        var snapshot: Task<LocalGitSnapshot, Error>?
    }

    private var watches: [String: Watch] = [:]

    func changes(at path: String, source: any InspectorSource) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuation.yield()
        watches[path, default: Watch()].subscribers[id] = continuation
        if watches[path]?.upstream == nil {
            watches[path]?.upstream = Task { [weak self] in
                var first = true
                for await _ in await source.repositoryChanges(at: path) {
                    if first { first = false; continue }
                    self?.broadcast(path)
                }
            }
        }
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.unsubscribe(id, from: path) } }
        return stream
    }

    func snapshot(at path: String, source: any InspectorSource) async throws -> LocalGitSnapshot {
        if let running = watches[path]?.snapshot { return try await running.value }
        let task = Task { try await source.localGit(at: path) }
        watches[path]?.snapshot = task
        defer { if watches[path]?.snapshot == task { watches[path]?.snapshot = nil } }
        return try await task.value
    }

    private func broadcast(_ path: String) {
        watches[path]?.snapshot = nil
        watches[path]?.subscribers.values.forEach { $0.yield() }
    }

    private func unsubscribe(_ id: UUID, from path: String) {
        guard var watch = watches[path] else { return }
        watch.subscribers[id] = nil
        if watch.subscribers.isEmpty {
            watch.upstream?.cancel()
            watches[path] = nil
        } else {
            watches[path] = watch
        }
    }
}

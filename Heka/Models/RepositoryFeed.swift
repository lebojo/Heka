import Foundation

@MainActor final class RepositoryFeed {
    static let shared = RepositoryFeed()

    private struct Watch {
        var subscribers: [UUID: AsyncStream<Void>.Continuation] = [:]
        var upstream: Task<Void, Never>?
        var upstreamID: UUID?
        var snapshot: Task<LocalGitSnapshot, Error>?
    }

    private var watches: [String: Watch] = [:]

    func changes(at path: String, source: any InspectorSource) -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID(), key = Self.key(path, source)
        watches[key, default: Watch()].subscribers[id] = continuation
        if watches[key]?.upstream == nil {
            let upstreamID = UUID()
            watches[key]?.upstreamID = upstreamID
            watches[key]?.upstream = Task { [weak self] in
                for await _ in await source.repositoryChanges(at: path) { self?.broadcast(key) }
                guard self?.watches[key]?.upstreamID == upstreamID else { return }
                self?.watches[key]?.upstream = nil
            }
        } else {
            continuation.yield()
        }
        continuation.onTermination = { [weak self] _ in Task { @MainActor in self?.unsubscribe(id, from: key) } }
        return stream
    }

    func snapshot(at path: String, source: any InspectorSource) async throws -> LocalGitSnapshot {
        let key = Self.key(path, source)
        if let running = watches[key]?.snapshot { return try await running.value }
        let task = Task { try await source.localGit(at: path) }
        watches[key]?.snapshot = task
        defer { if watches[key]?.snapshot == task { watches[key]?.snapshot = nil } }
        return try await task.value
    }

    static func key(_ path: String, _ source: any InspectorSource) -> String { "\(source.feedScope)\n\(path)" }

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

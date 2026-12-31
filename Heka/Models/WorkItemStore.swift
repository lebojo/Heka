#if os(macOS)
import Foundation
import Observation

enum WorkItemOutcome: Equatable, Sendable {
    case loaded(WorkItemPage)
    case failed(WorkItemError)
}

struct WorkItemStart: Identifiable, Equatable, Sendable {
    let item: WorkItem
    let projectID: UUID?

    var id: String { item.id }
}

@MainActor @Observable final class WorkItemStore {
    typealias Loader = @Sendable (String) async -> WorkItemOutcome?

    static let refreshInterval: Duration = .seconds(300)
    static let freshness: Duration = .seconds(60)

    private(set) var outcomes: [UUID: WorkItemOutcome] = [:]
    private(set) var loading: Set<UUID> = []
    var start: WorkItemStart?
    @ObservationIgnored private var loadedAt: [UUID: ContinuousClock.Instant] = [:]
    @ObservationIgnored private let loader: Loader

    init(loader: @escaping Loader = { await WorkItemStore.load(at: $0) }) {
        self.loader = loader
    }

    func invalidate(_ projectID: UUID) {
        loadedAt[projectID] = nil
    }

    func refresh(_ projectID: UUID, at path: String) async {
        let isFresh = loadedAt[projectID].map { $0.duration(to: .now) < Self.freshness } == true
        guard !isFresh else { return }
        loading.insert(projectID)
        defer { loading.remove(projectID) }
        guard let outcome = await loader(path), !Task.isCancelled else { return }
        if outcomes[projectID] != outcome { outcomes[projectID] = outcome }
        loadedAt[projectID] = .now
    }

    @concurrent static func load(at path: String) async -> WorkItemOutcome? {
        do {
            return .loaded(try await ForgeWorkItems.page(at: path))
        } catch is CancellationError {
            return nil
        } catch let error as WorkItemError {
            return .failed(error)
        } catch {
            return Task.isCancelled ? nil : .failed(.failed(error.localizedDescription))
        }
    }
}
#endif

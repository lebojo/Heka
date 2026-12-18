#if os(macOS)
import Foundation
import Observation

struct WorkItemSection: Identifiable, Equatable, Sendable {
    enum Kind: Hashable, Sendable {
        case project(UUID)
        case linear
        case jira
    }

    enum Outcome: Equatable, Sendable {
        case loaded(WorkItemPage)
        case failed(WorkItemError)
    }

    let kind: Kind
    let title: String
    var outcome: Outcome?

    var id: Kind { kind }

    var projectID: UUID? {
        if case .project(let id) = kind { id } else { nil }
    }
}

struct WorkItemStart: Identifiable, Equatable, Sendable {
    let item: WorkItem
    let projectID: UUID?

    var id: String { item.id }
}

@MainActor @Observable final class WorkItemStore {
    struct Inputs: Hashable, Sendable {
        struct Repository: Hashable, Sendable {
            let id: UUID
            let name: String
            let path: String
        }

        let projects: [Repository]
        let hiddenProjects: Int
        let jiraSite: String
        let jiraEmail: String
        let credentialsRevision: Int

        init(projects: [Project], settings: TaskSettings) {
            self.projects = projects.prefix(WorkItemStore.projectCap).map { Repository(id: $0.id, name: $0.name, path: $0.path) }
            hiddenProjects = max(0, projects.count - WorkItemStore.projectCap)
            jiraSite = settings.jiraSite
            jiraEmail = settings.jiraEmail
            credentialsRevision = settings.credentialsRevision
        }
    }

    typealias Loader = @Sendable (WorkItemSection.Kind, Inputs) async -> WorkItemSection.Outcome?

    nonisolated static let projectCap = 25
    static let concurrency = 4
    static let refreshInterval: Duration = .seconds(300)
    static let freshness: Duration = .seconds(60)

    private(set) var sections: [WorkItemSection] = []
    private(set) var isRefreshing = false
    private(set) var hiddenProjects = 0
    private(set) var refreshRequests = 0
    var start: WorkItemStart?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var loadedInputs: Inputs?
    @ObservationIgnored private var loadedAt: ContinuousClock.Instant?
    @ObservationIgnored private var isForced = false
    @ObservationIgnored private let loader: Loader

    init(loader: @escaping Loader = WorkItemStore.load) {
        self.loader = loader
    }

    func requestRefresh() {
        isForced = true
        refreshRequests += 1
    }

    func stop() {
        running?.cancel()
    }

    func refresh(_ inputs: Inputs) async {
        let isFresh = loadedAt.map { $0.duration(to: .now) < Self.freshness } == true
        let sameRepositories = loadedInputs?.projects == inputs.projects && loadedInputs?.hiddenProjects == inputs.hiddenProjects
        let changed: Set<WorkItemSection.Kind>? = !isForced && isFresh && sameRepositories ? [.linear, .jira] : nil
        guard isForced || !isFresh || loadedInputs != inputs else { return }
        isForced = false
        running?.cancel()
        let token = UUID()
        generation = token
        let task = Task { await self.reload(inputs, token: token, only: changed) }
        running = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func reload(_ inputs: Inputs, token: UUID, only: Set<WorkItemSection.Kind>?) async {
        let previous = Dictionary(sections.map { ($0.kind, $0.outcome) }, uniquingKeysWith: { first, _ in first })
        let kinds = inputs.projects.map { (WorkItemSection.Kind.project($0.id), $0.name) }
            + [(.linear, WorkItemSource.linear.title), (.jira, WorkItemSource.jira.title)]
        sections = kinds.map { WorkItemSection(kind: $0.0, title: $0.1, outcome: previous[$0.0] ?? nil) }
        hiddenProjects = inputs.hiddenProjects
        isRefreshing = true
        let loader = loader
        await withTaskGroup(of: (WorkItemSection.Kind, WorkItemSection.Outcome?).self) { group in
            var pending = kinds.map(\.0).filter { only?.contains($0) ?? true }.makeIterator()
            func addNext() {
                guard let kind = pending.next() else { return }
                group.addTask { (kind, await loader(kind, inputs)) }
            }
            for _ in 0..<Self.concurrency { addNext() }
            for await (kind, outcome) in group {
                guard generation == token, !Task.isCancelled else { break }
                if let outcome, let index = sections.firstIndex(where: { $0.kind == kind }), sections[index].outcome != outcome {
                    sections[index].outcome = outcome
                }
                addNext()
            }
            group.cancelAll()
        }
        guard generation == token else { return }
        isRefreshing = false
        guard !Task.isCancelled else { return }
        loadedInputs = inputs
        if only == nil { loadedAt = .now }
    }

    @concurrent static func load(_ kind: WorkItemSection.Kind, _ inputs: Inputs) async -> WorkItemSection.Outcome? {
        do {
            switch kind {
            case .project(let id):
                guard let project = inputs.projects.first(where: { $0.id == id }) else { return nil }
                return .loaded(try await ForgeWorkItems.page(at: project.path))
            case .linear:
                guard let key = try await SecretStore.load(.linearAPIKey), !key.isEmpty else { return .failed(.notConfigured(.linear)) }
                return .loaded(try await LinearClient.issues(apiKey: key))
            case .jira:
                guard let account = JiraAccount(site: inputs.jiraSite, email: inputs.jiraEmail,
                                                token: try await SecretStore.load(.jiraAPIToken) ?? "") else {
                    return .failed(.notConfigured(.jira))
                }
                return .loaded(try await JiraClient.issues(account: account))
            }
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

import Foundation
import UserNotifications

enum AutomationEventSource {
    static let maximumEvents = 50
    static let openPullRequestsQuery = """
    query($owner: String!, $name: String!, $limit: Int!) { repository(owner: $owner, name: $name) { \
    pullRequests(states: OPEN, first: $limit, orderBy: {field: CREATED_AT, direction: DESC}) { nodes { number title url createdAt } } } }
    """
    static let ownBranchesQuery = """
    query($owner: String!, $name: String!, $mine: String!, $limit: Int!) { repository(owner: $owner, name: $name) { defaultBranchRef { name } } \
    search(query: $mine, type: ISSUE, first: $limit) { nodes { ... on PullRequest { headRefName } } } }
    """

    @concurrent static func fetch(repository path: String, trigger: AutomationTrigger) async throws -> [AutomationOccurrence] {
        switch await InspectorService.hosting(at: path) {
        case .github: try await gitHub(path, trigger)
        case .gitlab: try await gitLab(path, trigger)
        }
    }

    private static func gitHub(_ path: String, _ trigger: AutomationTrigger, api: GitHubAPI = .shared) async throws -> [AutomationOccurrence] {
        let repository = try await GitHubAPI.repository(at: path)
        let limit = maximumEvents
        func graphQL(_ query: String, _ variables: [String: GitHubAPI.Variable]) async throws -> Data {
            try await api.graphQL(query, variables: ["owner": .string(repository.owner), "name": .string(repository.name), "limit": .int(limit)].merging(variables) { $1 },
                                  host: repository.host, at: path, timeout: 30)
        }
        func rest(_ endpoint: String, _ query: [URLQueryItem]) async throws -> Data {
            try await api.rest("repos/\(repository.owner)/\(repository.name)/" + endpoint, query: query, host: repository.host, at: path, timeout: 30)
        }
        switch trigger {
        case .changeRequestOpened:
            let data = try await graphQL(openPullRequestsQuery, [:])
            return try AutomationEventParser.gitHubPullRequests(AutomationEventParser.nodes(in: data, at: ["data", "repository", "pullRequests", "nodes"]))
        case .issueLabeled(let label):
            return try AutomationEventParser.gitHubLabeledIssues(await rest("issues/events", [URLQueryItem(name: "per_page", value: "100")]), label: label)
        case .checkFailed:
            async let own = graphQL(ownBranchesQuery, ["mine": .string("repo:\(repository.owner)/\(repository.name) is:pr is:open author:@me")])
            async let failed = rest("actions/runs", [URLQueryItem(name: "status", value: "failure"), URLQueryItem(name: "per_page", value: String(limit))])
            let ownData = try await own
            let fallback = try AutomationEventParser.gitHubDefaultBranch(AutomationEventParser.nodes(in: ownData, at: ["data", "repository"]))
            var branches = try AutomationEventParser.gitHubHeads(AutomationEventParser.nodes(in: ownData, at: ["data", "search", "nodes"]))
            if let fallback { branches.insert(fallback) }
            return try AutomationEventParser.gitHubFailedRuns(await failed, branches: branches)
        case .interval, .daily, .weekly:
            return []
        }
    }

    private static func gitLab(_ path: String, _ trigger: AutomationTrigger) async throws -> [AutomationOccurrence] {
        guard let glab = GitInvoker.executable(named: "glab", at: path) else {
            throw ReadCommandError(message: String(localized: GitHosting.gitlab.missingCLIMessage))
        }
        func read(_ endpoint: String) async throws -> Data { try await GitInvoker.read(glab, ["api", endpoint], at: path, timeout: 30) }
        switch trigger {
        case .changeRequestOpened:
            return try AutomationEventParser.gitLabMergeRequests(await read("projects/:id/merge_requests?state=opened&per_page=\(maximumEvents)"))
        case .issueLabeled(let label):
            return try AutomationEventParser.gitLabIssues(await read("projects/:id/issues?state=opened&labels=\(label.percentEncodedQueryValue)&per_page=\(maximumEvents)"))
        case .checkFailed:
            let fallback = try AutomationEventParser.gitLabDefaultBranch(await read("projects/:id"))
            var branches = try AutomationEventParser.gitLabSources(await read("projects/:id/merge_requests?scope=created_by_me&state=opened&per_page=\(maximumEvents)"))
            if let fallback { branches.insert(fallback) }
            return try AutomationEventParser.gitLabFailedPipelines(await read("projects/:id/pipelines?status=failed&per_page=\(maximumEvents)"), branches: branches)
        case .interval, .daily, .weekly:
            return []
        }
    }
}

@MainActor enum AutomationNotifier {
    static func post(title: String, body: String, terminal: UUID? = nil, store: WorkspaceStore, failed: @escaping @MainActor (String) -> Void) {
        if let terminal, store.frontTerminals.contains(terminal) { return }
        let content = AgentNotificationContent(title: title, body: body)
        Task {
            do { _ = try await AgentNotifications.post(content, identifier: terminal.map(AgentNotifications.identifier(for:)) ?? "automation-" + UUID().uuidString, terminal: terminal) }
            catch { failed(String(localized: "Heka couldn’t post the notification “\(title)”: \(error.localizedDescription) Check that notifications are allowed for Heka in the system settings.")) }
        }
    }
}

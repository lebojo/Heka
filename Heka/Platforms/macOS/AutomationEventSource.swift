import Foundation
import UserNotifications

enum AutomationEventSource {
    static let maximumEvents = 50
    static let slimIssueEvents = "[.[] | select(.event == \"labeled\") | {id, event, label: {name: .label.name}, created_at, issue: {number: .issue.number, title: .issue.title, html_url: .issue.html_url, pull_request: .issue.pull_request}}]"

    @concurrent static func fetch(repository path: String, trigger: AutomationTrigger) async throws -> [AutomationOccurrence] {
        switch await InspectorService.hosting(at: path) {
        case .github: try await gitHub(path, trigger)
        case .gitlab: try await gitLab(path, trigger)
        }
    }

    private static func gitHub(_ path: String, _ trigger: AutomationTrigger) async throws -> [AutomationOccurrence] {
        guard let gh = GitInvoker.executable(named: "gh", at: path) else {
            throw ReadCommandError(message: String(localized: GitHosting.github.missingCLIMessage))
        }
        func read(_ arguments: [String]) async throws -> Data { try await GitInvoker.read(gh, arguments, at: path, timeout: 30) }
        let limit = String(maximumEvents)
        switch trigger {
        case .changeRequestOpened:
            return try AutomationEventParser.gitHubPullRequests(await read(["pr", "list", "--state", "open", "--limit", limit, "--json", "number,title,url,createdAt"]))
        case .issueLabeled(let label):
            return try AutomationEventParser.gitHubLabeledIssues(await read(["api", "repos/{owner}/{repo}/issues/events?per_page=100", "--jq", Self.slimIssueEvents]), label: label)
        case .checkFailed:
            let fallback = try AutomationEventParser.gitHubDefaultBranch(await read(["repo", "view", "--json", "defaultBranchRef"]))
            var branches = try AutomationEventParser.gitHubHeads(await read(["pr", "list", "--author", "@me", "--state", "open", "--limit", limit, "--json", "headRefName"]))
            if let fallback { branches.insert(fallback) }
            return try AutomationEventParser.gitHubFailedRuns(await read(["run", "list", "--status", "failure", "--limit", limit, "--json",
                                                                         "databaseId,displayTitle,workflowName,url,createdAt,headBranch"]), branches: branches)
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

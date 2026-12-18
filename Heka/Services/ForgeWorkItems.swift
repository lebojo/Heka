#if os(macOS)
import Foundation

enum ForgeWorkItems {
    static let pageSize = 50
    static let outputLimit = 8_388_608

    static let githubQuery = """
    query($assigned: String!, $created: String!, $review: String!) { \
    assigned: search(query: $assigned, type: ISSUE, first: \(pageSize)) { ...page } \
    created: search(query: $created, type: ISSUE, first: \(pageSize)) { ...page } \
    review: search(query: $review, type: ISSUE, first: \(pageSize)) { ...page } } \
    fragment page on SearchResultItemConnection { issueCount nodes { __typename \
    ... on Issue { number title url body labels(first: 5) { nodes { name } } } \
    ... on PullRequest { number title url body isDraft headRefName isCrossRepository labels(first: 5) { nodes { name } } } } }
    """

    static let gitlabEndpoints = [
        "projects/:id/issues?state=opened&scope=assigned_to_me&per_page=\(pageSize)",
        "projects/:id/issues?state=opened&scope=created_by_me&per_page=\(pageSize)",
        "projects/:id/merge_requests?state=opened&scope=assigned_to_me&per_page=\(pageSize)",
        "projects/:id/merge_requests?state=opened&scope=created_by_me&per_page=\(pageSize)",
        "projects/:id/merge_requests?state=opened&scope=all&reviewer_username=:username&per_page=\(pageSize)",
    ]

    @concurrent static func page(at path: String) async throws -> WorkItemPage {
        let configuration = try await GitFilterGuard.shared.configuration(at: path)
        guard let url = configuration.remotes.primaryURL, let address = RemoteWebAddress(remoteURL: url) else { throw WorkItemError.noRemote }
        let host = address.hosting == .gitlab ? address.host : await GitHubAPI.host(of: address, remoteURL: url, at: path)
        guard let hosting = address.hosting ?? GitHosting(host: host) else { throw WorkItemError.noRemote }
        do {
            switch hosting {
            case .github: return try await github(at: path, address: address, host: host)
            case .gitlab: return try await gitlab(at: path, repository: address.path)
            }
        } catch let error as GitHubAPIError {
            throw error.workItemError(isDefaultHost: host.lowercased() == GitHubAPI.defaultHost)
        } catch let error as ReadCommandError {
            if let mapped = WorkItemError.forge(error.message, source: hosting == .github ? .github : .gitlab) { throw mapped }
            throw error
        }
    }

    @concurrent static func github(at path: String, address: RemoteWebAddress, host: String, api: GitHubAPI = .shared) async throws -> WorkItemPage {
        let scope = "repo:\(address.path) is:open"
        let data = try await api.graphQL(githubQuery, variables: ["assigned": .string("\(scope) assignee:@me"), "created": .string("\(scope) author:@me"),
                                                                  "review": .string("\(scope) is:pr review-requested:@me")],
                                         host: host, at: path, timeout: WorkItemHTTP.timeout, limit: outputLimit)
        return try WorkItemHTTP.decode(GitHubWorkItems.self, from: data).page(repository: address.path)
    }

    @concurrent static func gitlab(at path: String, repository: String, executable override: URL? = nil) async throws -> WorkItemPage {
        guard let glab = GitInvoker.executable(named: "glab", at: path, override: override) else {
            throw WorkItemError.failed(String(localized: GitHosting.gitlab.missingCLIMessage))
        }
        let user = try WorkItemHTTP.decode(GitLabUser.self, from: try await GitInvoker.read(glab, ["api", "user"], at: path, timeout: WorkItemHTTP.timeout, limit: outputLimit))
        var lists: [[GitLabWorkItem]] = []
        for endpoint in gitlabEndpoints {
            let data = try await GitInvoker.read(glab, ["api", endpoint.replacingOccurrences(of: ":username", with: user.username.percentEncodedQueryValue)],
                                                 at: path, timeout: WorkItemHTTP.timeout, limit: outputLimit)
            lists.append(try gitlabItems(from: data))
        }
        return gitlabPage(lists, repository: repository)
    }

    static func gitlabItems(from data: Data) throws -> [GitLabWorkItem] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode([GitLabWorkItem].self, from: data) }
        catch { throw WorkItemError.unreadable(error.localizedDescription) }
    }

    static func gitlabPage(_ lists: [[GitLabWorkItem]], repository: String) -> WorkItemPage {
        var seen: Set<String> = []
        let items = lists.joined().compactMap { $0.workItem(repository: repository) }.filter { seen.insert($0.id).inserted }
        return WorkItemPage(items: items, isTruncated: lists.contains { $0.count >= pageSize })
    }
}

extension GitHubAPIError {
    func workItemError(isDefaultHost: Bool) -> WorkItemError {
        switch self {
        case .notSignedIn where isDefaultHost, .tokenRejected where isDefaultHost: .signedOut(.github)
        case .notFound: .notFound(.github)
        case .rateLimited(let date): .rateLimited(retryAfter: date.map { max(0, $0.timeIntervalSinceNow) })
        case .offline: .offline
        case .timedOut: .timedOut
        default: .failed(errorDescription ?? "")
        }
    }
}
#endif

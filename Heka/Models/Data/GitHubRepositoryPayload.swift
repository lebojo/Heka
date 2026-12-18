import Foundation

struct GitHubRepositoryPayload: Decodable, Sendable {
    struct Workflow: Decodable, Sendable {
        let name: String?
    }

    struct WorkflowRun: Decodable, Sendable {
        let workflow: Workflow?
    }

    struct CheckSuite: Decodable, Sendable {
        let workflowRun: WorkflowRun?
    }

    struct Context: Decodable, Sendable {
        let name: String?
        let context: String?
        let status: String?
        let conclusion: String?
        let state: String?
        let detailsUrl: String?
        let targetUrl: String?
        let startedAt: String?
        let completedAt: String?
        let checkSuite: CheckSuite?

        var check: RemoteCheck {
            RemoteCheck(name: name, context: context, status: status, conclusion: conclusion, state: state, detailsUrl: detailsUrl,
                        targetUrl: targetUrl, startedAt: startedAt, completedAt: completedAt, workflowName: checkSuite?.workflowRun?.workflow?.name)
        }
    }

    struct Nodes<Node: Decodable & Sendable>: Decodable, Sendable {
        let nodes: [Node?]
    }

    struct Rollup: Decodable, Sendable {
        let contexts: Nodes<Context>
    }

    struct Commit: Decodable, Sendable {
        let statusCheckRollup: Rollup?
    }

    struct CommitNode: Decodable, Sendable {
        let commit: Commit
    }

    struct PullRequest: Decodable, Sendable {
        let number: Int
        let title: String
        let url: String
        let state: String
        let isDraft: Bool
        let headRefName: String
        let headRefOid: String
        let baseRefName: String
        let reviewDecision: String?
        let isCrossRepository: Bool
        let headRepositoryOwner: Owner?
        let commits: Nodes<CommitNode>

        var changeRequest: ChangeRequest {
            let contexts = commits.nodes.last??.commit.statusCheckRollup?.contexts.nodes ?? []
            return ChangeRequest(number: number, title: title, url: url, state: state, isDraft: isDraft, headRefName: headRefName,
                                 headRefOid: headRefOid, baseRefName: baseRefName, reviewDecision: reviewDecision,
                                 statusCheckRollup: RemoteCheck.numbered(contexts.compactMap { $0?.check }))
        }
    }

    struct Owner: Decodable, Sendable {
        let login: String
    }

    struct Parent: Decodable, Sendable {
        let nameWithOwner: String
        let url: String
        let description: String?
        let pullRequests: Nodes<PullRequest>?
    }

    struct Repository: Decodable, Sendable {
        let nameWithOwner: String
        let url: String
        let description: String?
        let owner: Owner?
        let pullRequests: Nodes<PullRequest>?
        let parent: Parent?
    }

    struct Payload: Decodable, Sendable {
        let repository: Repository?
    }

    let data: Payload

    static let query = """
    query($owner: String!, $name: String!, $branch: String!, $withPullRequest: Boolean!) { repository(owner: $owner, name: $name) { \
    nameWithOwner url description owner { login } \
    pullRequests(headRefName: $branch, first: 10, orderBy: {field: CREATED_AT, direction: DESC}) @include(if: $withPullRequest) { nodes { ...pullRequest } } \
    parent @include(if: $withPullRequest) { nameWithOwner url description \
    pullRequests(headRefName: $branch, first: 10, orderBy: {field: CREATED_AT, direction: DESC}) { nodes { ...pullRequest } } } } } \
    fragment pullRequest on PullRequest { number title url state isDraft headRefName headRefOid baseRefName reviewDecision isCrossRepository \
    headRepositoryOwner { login } \
    commits(last: 1) { nodes { commit { statusCheckRollup { contexts(first: 100) { nodes { __typename \
    ... on CheckRun { name status conclusion detailsUrl startedAt completedAt checkSuite { workflowRun { workflow { name } } } } \
    ... on StatusContext { context state targetUrl } } } } } } } }
    """

    var repository: RemoteRepository? { resolved?.repository }

    var changeRequest: ChangeRequest? { resolved?.pullRequest?.changeRequest }

    private var resolved: (repository: RemoteRepository, pullRequest: PullRequest?)? {
        guard let repository = data.repository else { return nil }
        let fork = RemoteRepository(nameWithOwner: repository.nameWithOwner, url: repository.url, description: repository.description)
        let own = Self.preferred(repository.pullRequests?.nodes.compactMap { $0 }.filter { !$0.isCrossRepository } ?? [])
        if let own { return (fork, own) }
        if let parent = repository.parent, let owner = repository.owner?.login {
            let fromFork = parent.pullRequests?.nodes.compactMap { $0 }.filter {
                $0.isCrossRepository && $0.headRepositoryOwner?.login.caseInsensitiveCompare(owner) == .orderedSame
            } ?? []
            if let found = Self.preferred(fromFork) {
                return (RemoteRepository(nameWithOwner: parent.nameWithOwner, url: parent.url, description: parent.description), found)
            }
        }
        return (fork, nil)
    }

    private static func preferred(_ candidates: [PullRequest]) -> PullRequest? {
        candidates.first { $0.state == "OPEN" } ?? candidates.first
    }
}

struct GitHubWorkflowRuns: Decodable, Sendable {
    struct Run: Decodable, Sendable {
        let id: Int
        let displayTitle: String?
        let name: String?
        let status: String?
        let conclusion: String?
        let headSha: String
        let htmlUrl: String
        let runStartedAt: String?
        let updatedAt: String?

        var pipelineRun: PipelineRun {
            PipelineRun(databaseId: id, displayTitle: displayTitle ?? "", workflowName: name ?? "", status: status ?? "", conclusion: conclusion ?? "",
                        headSha: headSha, url: htmlUrl, startedAt: runStartedAt, updatedAt: updatedAt)
        }
    }

    let workflowRuns: [Run]

    static func runs(from data: Data) throws -> [PipelineRun] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(GitHubWorkflowRuns.self, from: data).workflowRuns.map(\.pipelineRun)
    }
}

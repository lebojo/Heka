import Foundation

struct LabelNodes: Decodable, Sendable {
    struct Node: Decodable, Sendable {
        let name: String
    }

    let nodes: [Node]

    var names: [String] { nodes.map(\.name) }
}

struct GitHubWorkItems: Decodable, Sendable {
    struct Search: Decodable, Sendable {
        let issueCount: Int
        let nodes: [Node?]
    }

    struct Node: Decodable, Sendable {
        let typename: String?
        let number: Int?
        let title: String?
        let url: String?
        let body: String?
        let isDraft: Bool?
        let headRefName: String?
        let isCrossRepository: Bool?
        let labels: LabelNodes?

        private enum CodingKeys: String, CodingKey {
            case typename = "__typename", number, title, url, body, isDraft, headRefName, isCrossRepository, labels
        }
    }

    struct Searches: Decodable, Sendable {
        let assigned: Search
        let created: Search
        let review: Search
    }

    let data: Searches

    func page(repository: String) -> WorkItemPage {
        let searches = [data.assigned, data.created, data.review]
        var seen: Set<String> = []
        let items = searches.flatMap(\.nodes).compactMap { $0?.workItem(repository: repository) }.filter { seen.insert($0.id).inserted }
        return WorkItemPage(items: items, isTruncated: searches.contains { $0.issueCount > $0.nodes.count })
    }
}

extension GitHubWorkItems.Node {
    func workItem(repository: String) -> WorkItem? {
        guard let number, let title, let url = URL(webAddress: url) else { return nil }
        let isChangeRequest = typename == "PullRequest"
        return WorkItem(source: .github, kind: isChangeRequest ? .changeRequest : .issue, identifier: "#\(number)", title: title,
                        state: isDraft == true ? String(localized: "Draft") : "", labels: labels?.names ?? [],
                        container: repository, url: url, details: body,
                        headBranch: isChangeRequest && isCrossRepository != true ? headRefName : nil)
    }
}

struct GitLabUser: Decodable, Sendable {
    let username: String
}

struct GitLabWorkItem: Decodable, Sendable {
    let iid: Int
    let title: String
    let description: String?
    let webUrl: String
    let labels: [String]?
    let sourceBranch: String?
    let draft: Bool?
    let sourceProjectId: Int?
    let targetProjectId: Int?

    func workItem(repository: String) -> WorkItem? {
        guard let url = URL(webAddress: webUrl) else { return nil }
        let isChangeRequest = sourceBranch != nil
        return WorkItem(source: .gitlab, kind: isChangeRequest ? .changeRequest : .issue,
                        identifier: (isChangeRequest ? "!" : "#") + String(iid), title: title,
                        state: draft == true ? String(localized: "Draft") : "", labels: labels ?? [],
                        container: repository, url: url, details: description,
                        headBranch: sourceProjectId == targetProjectId ? sourceBranch : nil)
    }
}

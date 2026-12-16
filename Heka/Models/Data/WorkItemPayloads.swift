import Foundation

struct GraphQLFailure: Decodable, Sendable {
    struct Extensions: Decodable, Sendable {
        let code: String?
    }

    let message: String?
    let extensions: Extensions?
}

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

struct LinearIssues: Decodable, Sendable {
    struct Payload: Decodable, Sendable {
        let viewer: Viewer
    }

    struct Viewer: Decodable, Sendable {
        let name: String?
        let assignedIssues: Connection?
    }

    struct Connection: Decodable, Sendable {
        let nodes: [Issue]
        let pageInfo: PageInfo
    }

    struct PageInfo: Decodable, Sendable {
        let hasNextPage: Bool
        let endCursor: String?
    }

    struct Named: Decodable, Sendable {
        let name: String
        let key: String?
    }

    struct Issue: Decodable, Sendable {
        let identifier: String
        let title: String
        let description: String?
        let url: String
        let branchName: String?
        let priority: Double?
        let priorityLabel: String?
        let state: Named?
        let team: Named?
        let labels: LabelNodes?

        var workItem: WorkItem? {
            guard let url = URL(webAddress: url) else { return nil }
            let priorityLabels = (priority ?? 0) > 0 ? [priorityLabel].compactMap { $0 } : []
            return WorkItem(source: .linear, identifier: identifier, title: title, state: state?.name ?? "",
                            labels: priorityLabels + (labels?.names ?? []), container: team?.key ?? team?.name, url: url,
                            details: description, suggestedBranch: branchName)
        }
    }

    let data: Payload?
    let errors: [GraphQLFailure]?
}

struct JiraIssues: Decodable, Sendable {
    struct Named: Decodable, Sendable {
        let name: String?
        let key: String?
    }

    struct Fields: Decodable, Sendable {
        let summary: String?
        let description: JiraDocument?
        let status: Named?
        let priority: Named?
        let labels: [String]?
        let project: Named?

        private enum CodingKeys: String, CodingKey { case summary, description, status, priority, labels, project }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            summary = try container.decodeIfPresent(String.self, forKey: .summary)
            description = try? container.decodeIfPresent(JiraDocument.self, forKey: .description)
            status = try container.decodeIfPresent(Named.self, forKey: .status)
            priority = try container.decodeIfPresent(Named.self, forKey: .priority)
            labels = try container.decodeIfPresent([String].self, forKey: .labels)
            project = try container.decodeIfPresent(Named.self, forKey: .project)
        }
    }

    struct Issue: Decodable, Sendable {
        let key: String
        let fields: Fields

        func workItem(site: URL) -> WorkItem {
            WorkItem(source: .jira, identifier: key, title: fields.summary ?? key, state: fields.status?.name ?? "",
                     labels: [fields.priority?.name].compactMap { $0 } + (fields.labels ?? []), container: fields.project?.key,
                     url: site.appending(path: "browse").appending(path: key), details: fields.description?.markdown)
        }
    }

    let issues: [Issue]
    let nextPageToken: String?
    let isLast: Bool?
}

struct JiraUser: Decodable, Sendable {
    let displayName: String?
    let emailAddress: String?
}

struct JiraDocument: Decodable, Sendable {
    struct Mark: Decodable, Sendable {
        let type: String
        let href: String?

        private enum CodingKeys: String, CodingKey { case type, attrs }
        private enum AttributeKeys: String, CodingKey { case href }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = try container.decode(String.self, forKey: .type)
            href = try? container.nestedContainer(keyedBy: AttributeKeys.self, forKey: .attrs).decodeIfPresent(String.self, forKey: .href)
        }
    }

    let type: String
    let text: String?
    let content: [JiraDocument]?
    let marks: [Mark]?
    let level: Int?
    let language: String?
    let attributeText: String?
    let url: String?

    private enum CodingKeys: String, CodingKey { case type, text, content, marks, attrs }
    private enum AttributeKeys: String, CodingKey { case level, language, text, url, shortName }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        content = try container.decodeIfPresent([JiraDocument].self, forKey: .content)
        marks = try? container.decodeIfPresent([Mark].self, forKey: .marks)
        let attributes = try? container.nestedContainer(keyedBy: AttributeKeys.self, forKey: .attrs)
        level = try? attributes?.decodeIfPresent(Int.self, forKey: .level)
        language = try? attributes?.decodeIfPresent(String.self, forKey: .language)
        attributeText = (try? attributes?.decodeIfPresent(String.self, forKey: .text)) ?? (try? attributes?.decodeIfPresent(String.self, forKey: .shortName))
        url = try? attributes?.decodeIfPresent(String.self, forKey: .url)
    }

    var markdown: String {
        block(indent: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var children: [JiraDocument] { content ?? [] }
    private var inline: String { children.map(\.inlineText).joined() }
    private var plainText: String { text ?? children.map(\.plainText).joined() }

    private var inlineText: String {
        switch type {
        case "text": markedText
        case "hardBreak": "\n"
        case "mention", "emoji", "status", "date": attributeText ?? ""
        case "inlineCard": url ?? ""
        default: inline
        }
    }

    private var markedText: String {
        var result = text ?? ""
        for mark in marks ?? [] {
            switch mark.type {
            case "code": result = "`\(result)`"
            case "strong": result = "**\(result)**"
            case "em": result = "*\(result)*"
            case "strike": result = "~~\(result)~~"
            case "link": if let href = mark.href { result = "[\(result)](\(href))" }
            default: break
            }
        }
        return result
    }

    private func block(indent: String) -> String {
        switch type {
        case "paragraph": return indent + inline + "\n\n"
        case "heading": return indent + String(repeating: "#", count: min(max(level ?? 1, 1), 6)) + " " + inline + "\n\n"
        case "codeBlock": return "\(indent)```\(language ?? "")\n\(plainText)\n\(indent)```\n\n"
        case "rule": return indent + "---\n\n"
        case "blockquote": return children.map { $0.block(indent: indent + "> ") }.joined()
        case "bulletList", "orderedList":
            let items = children.enumerated().map { index, item in
                item.listItem(marker: type == "orderedList" ? "\(index + 1). " : "- ", indent: indent)
            }
            return items.joined() + "\n"
        default:
            return children.isEmpty ? (text.map { indent + $0 + "\n\n" } ?? "") : children.map { $0.block(indent: indent) }.joined()
        }
    }

    private func listItem(marker: String, indent: String) -> String {
        let nested = indent + String(repeating: " ", count: marker.count)
        let parts = children.map { child in
            child.type == "paragraph" ? child.inline + "\n" : child.block(indent: nested)
        }
        return indent + marker + parts.joined().trimmingCharacters(in: .newlines) + "\n"
    }
}

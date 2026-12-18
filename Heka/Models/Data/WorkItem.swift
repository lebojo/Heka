import Foundation

enum WorkItemSource: String, Hashable, Sendable {
    case github, gitlab, linear, jira

    var title: String {
        switch self {
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .linear: "Linear"
        case .jira: "Jira"
        }
    }

    var isForge: Bool { self == .github || self == .gitlab }
}

struct WorkItem: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case issue, changeRequest
    }

    static let descriptionLimit = 20_000

    let source: WorkItemSource
    let kind: Kind
    let identifier: String
    let title: String
    let state: String
    let labels: [String]
    let container: String?
    let url: URL
    let details: String
    let suggestedBranch: String?
    let headBranch: String?

    var id: String { url.absoluteString }
    var projectMemoryKey: String { "\(source.rawValue):\(container ?? "")" }

    init(source: WorkItemSource, kind: Kind = .issue, identifier: String, title: String, state: String, labels: [String] = [],
         container: String? = nil, url: URL, details: String?, suggestedBranch: String? = nil, headBranch: String? = nil) {
        self.source = source
        self.kind = kind
        self.identifier = identifier
        self.title = title
        self.state = state
        self.labels = labels
        self.container = container
        self.url = url
        self.details = String((details ?? "").prefix(Self.descriptionLimit))
        self.suggestedBranch = suggestedBranch
        self.headBranch = headBranch
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || title.localizedStandardContains(query) || identifier.localizedStandardContains(query)
            || labels.contains { $0.localizedStandardContains(query) }
    }
}

struct WorkItemPage: Equatable, Sendable {
    var items: [WorkItem]
    var isTruncated = false
}

extension URL {
    init?(webAddress text: String?) {
        guard let text, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host() != nil else { return nil }
        self = url
    }
}

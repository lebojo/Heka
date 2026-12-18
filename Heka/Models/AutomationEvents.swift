import Foundation

enum AutomationEventParser {
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        if let date = try? Date(text, strategy: .iso8601) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    static func gitHubPullRequests(_ data: Data) throws -> [AutomationOccurrence] {
        try items(data).compactMap { occurrence($0, kind: "pr", number: "number", title: "title", url: "url", date: "createdAt", prefix: String(localized: "Pull request")) }
    }

    static func gitLabMergeRequests(_ data: Data) throws -> [AutomationOccurrence] {
        try items(data).compactMap { occurrence($0, kind: "mr", number: "iid", title: "title", url: "web_url", date: "created_at", prefix: String(localized: "Merge request")) }
    }

    static func gitHubIssues(_ data: Data) throws -> [AutomationOccurrence] {
        try items(data).compactMap { occurrence($0, kind: "issue", number: "number", title: "title", url: "url", date: "createdAt", prefix: String(localized: "Issue")) }
    }

    static func gitHubLabeledIssues(_ data: Data, label: String) throws -> [AutomationOccurrence] {
        try items(data).compactMap { item in
            guard item["event"] as? String == "labeled", let name = (item["label"] as? [String: Any])?["name"] as? String,
                  name.caseInsensitiveCompare(label) == .orderedSame, let issue = item["issue"] as? [String: Any], !(issue["pull_request"] is [String: Any]),
                  let eventID = (item["id"] as? NSNumber)?.int64Value, let number = (issue["number"] as? NSNumber)?.int64Value,
                  let created = date(item["created_at"] as? String) else { return nil }
            let title = (issue["title"] as? String).map { ": " + $0 } ?? ""
            let link = (issue["html_url"] as? String).flatMap { $0.hasPrefix("https://") ? $0 : nil }
            let issueNumber = String(number)
            return AutomationOccurrence(id: "labeled:\(eventID)", date: created, title: String(localized: "Issue #\(issueNumber) labeled “\(name)”") + title, url: link)
        }
    }

    static func gitLabIssues(_ data: Data) throws -> [AutomationOccurrence] {
        try items(data).compactMap { occurrence($0, kind: "issue", number: "iid", title: "title", url: "web_url", date: "created_at", prefix: String(localized: "Issue")) }
    }

    static func gitHubFailedRuns(_ data: Data, branches: Set<String>) throws -> [AutomationOccurrence] {
        guard let runs = try object(data)["workflow_runs"] as? [[String: Any]] else { throw unexpected }
        return runs.filter { branches.contains($0["head_branch"] as? String ?? "") }.compactMap { item in
            let branch = item["head_branch"] as? String ?? ""
            let name = [item["name"] as? String, item["display_title"] as? String].compactMap { $0 }.joined(separator: " – ")
            return occurrence(item, kind: "run", number: "id", title: nil, url: "html_url", date: "created_at",
                              prefix: String(localized: "Check failed on \(branch)") + (name.isEmpty ? "" : ": " + name))
        }
    }

    static func gitLabFailedPipelines(_ data: Data, branches: Set<String>) throws -> [AutomationOccurrence] {
        try items(data).filter { branches.contains($0["ref"] as? String ?? "") }.compactMap { item in
            let branch = item["ref"] as? String ?? ""
            return occurrence(item, kind: "pipeline", number: "id", title: nil, url: "web_url", date: "created_at",
                              prefix: String(localized: "Pipeline failed on \(branch)"))
        }
    }

    static func gitHubDefaultBranch(_ data: Data) throws -> String? {
        (try object(data)["defaultBranchRef"] as? [String: Any])?["name"] as? String
    }

    static func gitHubHeads(_ data: Data) throws -> Set<String> {
        Set(try items(data).compactMap { $0["headRefName"] as? String })
    }

    static func gitLabDefaultBranch(_ data: Data) throws -> String? {
        try object(data)["default_branch"] as? String
    }

    static func gitLabSources(_ data: Data) throws -> Set<String> {
        Set(try items(data).compactMap { $0["source_branch"] as? String })
    }

    static func nodes(in data: Data, at keys: [String]) throws -> Data {
        var value = try JSONSerialization.jsonObject(with: data)
        for key in keys {
            guard let next = (value as? [String: Any])?[key] else { throw unexpected }
            value = next
        }
        guard JSONSerialization.isValidJSONObject(value) else { throw unexpected }
        return try JSONSerialization.data(withJSONObject: value)
    }

    private static func object(_ data: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw unexpected }
        return object
    }

    private static func items(_ data: Data) throws -> [[String: Any]] {
        guard let array = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { throw unexpected }
        return array
    }

    private static func occurrence(_ item: [String: Any], kind: String, number: String, title: String?, url: String, date: String, prefix: String) -> AutomationOccurrence? {
        guard let identifier = (item[number] as? NSNumber)?.int64Value, let created = Self.date(item[date] as? String) else { return nil }
        let text = title.flatMap { item[$0] as? String }
        let link = (item[url] as? String).flatMap { $0.hasPrefix("https://") || $0.hasPrefix("http://") ? $0 : nil }
        return AutomationOccurrence(id: "\(kind):\(identifier)", date: created, title: text.map { "\(prefix) #\(identifier): \($0)" } ?? prefix, url: link)
    }

    private static var unexpected: WorkspaceError {
        WorkspaceError(message: String(localized: "The reply from GitHub or GitLab wasn’t in the expected format. Try again later, and update glab if the project is on GitLab."))
    }
}

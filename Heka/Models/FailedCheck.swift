import Foundation

struct FailedCheck: Identifiable, Hashable, Sendable {
    enum Log: Hashable, Sendable {
        case githubRun(repository: String?, id: String, job: String?)
        case gitlabJob(project: String, id: String)
        case gitlabPipeline(project: String, id: String)
        case external(host: String?)
    }

    static let failures: Set<String> = ["FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE"]

    let id: String
    let name: String
    let workflow: String?
    let commit: String?
    let url: String?
    let hosting: GitHosting
    let log: Log

    static func isFailure(_ result: String) -> Bool {
        failures.contains(result.uppercased())
    }

    init?(_ check: RemoteCheck, commit: String?, in remote: RemoteSnapshot) {
        guard Self.isFailure(check.result) else { return nil }
        id = "check\u{0}" + check.id
        name = check.title
        workflow = check.workflowName.flatMap { $0.isEmpty ? nil : $0 }
        self.commit = commit.flatMap { $0.isEmpty ? nil : $0 }
        url = check.url
        hosting = remote.hosting
        log = Self.log(at: check.url, hosting: remote.hosting, repository: remote.repository)
    }

    init?(_ run: PipelineRun, in remote: RemoteSnapshot) {
        guard Self.isFailure(run.result) else { return nil }
        id = "run\u{0}\(run.databaseId)"
        name = run.workflowName.isEmpty ? run.displayTitle : run.workflowName
        workflow = run.workflowName.isEmpty || run.displayTitle.isEmpty ? nil : run.displayTitle
        commit = run.headSha.isEmpty ? nil : run.headSha
        url = run.url
        hosting = remote.hosting
        switch remote.hosting {
        case .github: log = .githubRun(repository: nil, id: String(run.databaseId), job: nil)
        case .gitlab: log = Self.log(at: run.url, hosting: .gitlab, repository: remote.repository)
        }
    }

    var logUnavailableReason: String? {
        guard case .external(let host) = log else { return nil }
        let provider = host ?? String(localized: "an external provider")
        return switch hosting {
        case .github: String(localized: "This check is reported by \(provider), not by GitHub Actions, so gh can’t read its log. Open its page to see why it failed.")
        case .gitlab: String(localized: "This check is reported by \(provider), not by a GitLab job, so glab can’t read its log. Open its page to see why it failed.")
        }
    }

    static func log(at address: String?, hosting: GitHosting, repository: RemoteRepository) -> Log {
        guard let address, let url = URL(string: address), let host = url.host()?.lowercased() else { return .external(host: nil) }
        guard host == URL(string: repository.url)?.host()?.lowercased() else { return .external(host: host) }
        let parts = url.path.split(separator: "/").map(String.init)
        switch hosting {
        case .github:
            guard parts.count >= 5, parts[2] == "actions", parts[3] == "runs", isIdentifier(parts[4]) else { return .external(host: host) }
            let job = parts.count >= 7 && parts[5] == "job" && isIdentifier(parts[6]) ? parts[6] : nil
            return .githubRun(repository: "https://\(host)/\(parts[0])/\(parts[1])", id: parts[4], job: job)
        case .gitlab:
            guard let dash = parts.firstIndex(of: "-"), dash > 0, parts.count == dash + 3, isIdentifier(parts[dash + 2]) else { return .external(host: host) }
            let project = parts[..<dash].joined(separator: "/")
            switch parts[dash + 1] {
            case "jobs": return .gitlabJob(project: project, id: parts[dash + 2])
            case "pipelines": return .gitlabPipeline(project: project, id: parts[dash + 2])
            default: return .external(host: host)
            }
        }
    }

    private static func isIdentifier(_ text: String) -> Bool {
        !text.isEmpty && text.count <= 20 && text.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

enum CheckLog {
    static let fetchLimit = 262_144
    static let promptBudget = 40_000
    static let minimumShare = 4_000
    static let fetchedChecks = 8

    static func share(among count: Int) -> Int {
        max(minimumShare, promptBudget / max(1, count))
    }

    static func tail(_ log: String, limit: Int) -> (text: String, isTruncated: Bool) {
        let clean = strippingControlSequences(log).trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count > limit else { return (clean, false) }
        let kept = clean.suffix(limit)
        if clean[clean.index(before: kept.startIndex)].isNewline { return (String(kept), true) }
        guard let lineStart = kept.firstIndex(where: \.isNewline).map(kept.index(after:)), lineStart < kept.endIndex else { return (String(kept), true) }
        return (String(kept[lineStart...]), true)
    }

    static func strippingControlSequences(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.value == 0x1B || $0.value == 0x0D || $0.value == 0xFEFF }) else { return text }
        var result = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        var previousWasReturn = false
        while let scalar = scalars.next() {
            if previousWasReturn, scalar.value != 0x0A { result.append("\n") }
            previousWasReturn = scalar.value == 0x0D
            switch scalar.value {
            case 0x0D, 0xFEFF: continue
            case 0x1B:
                guard let next = scalars.next() else { continue }
                switch next {
                case "[": while let parameter = scalars.next(), !(0x40...0x7E).contains(parameter.value) {}
                case "]":
                    while let payload = scalars.next() {
                        if payload.value == 0x07 { break }
                        if payload.value == 0x1B { _ = scalars.next(); break }
                    }
                case "(", ")": _ = scalars.next()
                default: continue
                }
            default: result.append(scalar)
            }
        }
        return String(result).split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.hasPrefix("section_start:") && !$0.hasPrefix("section_end:") }.joined(separator: "\n")
    }

    static func failure(_ detail: String, hosting: GitHosting) -> String {
        let text = detail.lowercased()
        let cli = hosting.cli
        let reason: String
        if text.contains("auth login") || text.contains("not logged in") || text.contains("http 401") || text.contains("unauthorized") {
            reason = String(localized: "\(cli) isn’t signed in to \(hosting.title). Run \(cli) auth login in a terminal, then open this sheet again.")
        } else if text.contains("http 410") || text.contains("expired") || text.contains("http 404") || text.contains("not found") {
            reason = String(localized: "\(hosting.title) no longer has this log: it expired, was deleted, or your account can’t read it.")
        } else if text.contains("in progress") || text.contains("still running") {
            reason = String(localized: "The run hasn’t finished, so its log isn’t available yet. Try again once it has ended.")
        } else {
            reason = String(localized: "\(cli) couldn’t fetch the log.")
        }
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? reason : reason + " " + String(localized: "Details: \(String(trimmed.suffix(500)))")
    }
}

import Foundation

enum WorkItemError: Error, Equatable, Sendable {
    case notConfigured(WorkItemSource)
    case invalidCredentials(WorkItemSource)
    case signedOut(WorkItemSource)
    case notFound(WorkItemSource)
    case rateLimited(retryAfter: TimeInterval?)
    case offline
    case timedOut
    case server(status: Int)
    case noRemote
    case unreadable(String)
    case failed(String)

    var needsSettings: Bool {
        switch self {
        case .notConfigured, .invalidCredentials: true
        default: false
        }
    }

    var isMuted: Bool {
        switch self {
        case .notConfigured, .noRemote: true
        default: false
        }
    }

    var message: String {
        switch self {
        case .notConfigured(let source):
            String(localized: "\(source.title) isn’t connected. Add your credentials in Settings › Tasks.")
        case .invalidCredentials(let source):
            String(localized: "\(source.title) refused the credentials. Check them in Settings › Tasks.")
        case .signedOut(let source):
            String(localized: "You’re not signed in to \(source.title). Run \(source == .github ? "gh" : "glab") auth login in a terminal, then refresh.")
        case .notFound(let source):
            switch source {
            case .jira: String(localized: "Jira doesn’t know this site address. Check it in Settings › Tasks.")
            case .linear: String(localized: "Linear couldn’t find what was asked for. Refresh to try again.")
            case .github, .gitlab: String(localized: "\(source.title) can’t find this repository, or your account can’t see it. Check the project’s remote and your access.")
            }
        case .rateLimited(let retryAfter?):
            String(localized: "Too many requests. Try again in \(Self.delay(retryAfter)).")
        case .rateLimited(nil):
            String(localized: "Too many requests. Try again later.")
        case .offline:
            String(localized: "No Internet connection. Check your network, then refresh.")
        case .timedOut:
            String(localized: "The server didn’t answer in time. Refresh to try again.")
        case .server(let status):
            String(localized: "The server answered with an error (HTTP \(status)). Refresh to try again later.")
        case .noRemote:
            String(localized: "This project has no GitHub or GitLab remote.")
        case .unreadable(let reason):
            String(localized: "The answer couldn’t be read: \(reason)")
        case .failed(let reason):
            reason
        }
    }

    static func describe(_ error: any Error) -> String {
        (error as? WorkItemError)?.message ?? error.localizedDescription
    }

    private static func delay(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(1, seconds.rounded(.up))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, maximumUnitCount: 2))
    }

    static func http(status: Int, headers: [String: String], source: WorkItemSource, code: String? = nil, now: Date = .now) -> WorkItemError? {
        let headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        if status == 429 || code == "RATELIMITED" { return .rateLimited(retryAfter: retryDelay(headers, now: now)) }
        if status == 401 || status == 403 || code == "AUTHENTICATION_ERROR"
            || headers["x-seraph-loginreason"]?.contains("AUTHENTICATED_FAILED") == true { return .invalidCredentials(source) }
        if status == 404 { return .notFound(source) }
        return (200..<300).contains(status) ? nil : .server(status: status)
    }

    private static func bounded(_ seconds: TimeInterval) -> TimeInterval? {
        seconds.isFinite ? min(seconds, 31_536_000) : nil
    }

    static func retryDelay(_ headers: [String: String], now: Date) -> TimeInterval? {
        if let seconds = headers["retry-after"].flatMap(TimeInterval.init), seconds >= 0 { return bounded(seconds) }
        if let milliseconds = headers["x-ratelimit-requests-reset"].flatMap(TimeInterval.init) {
            return bounded(max(0, milliseconds / 1000 - now.timeIntervalSince1970))
        }
        if let date = ForgeDate.parse(headers["x-ratelimit-reset"]) { return bounded(max(0, date.timeIntervalSince(now))) }
        return nil
    }

    static func forge(_ failure: String, source: WorkItemSource) -> WorkItemError? {
        let text = failure.lowercased()
        if ["auth login", "not logged in", "authentication required", "bad credentials", "http 401", "401 unauthorized"].contains(where: text.contains) {
            return .signedOut(source)
        }
        if ["rate limit", "http 429", "too many requests"].contains(where: text.contains) { return .rateLimited(retryAfter: nil) }
        if ["could not resolve to a repository", "http 404", "404 not found", "project not found"].contains(where: text.contains) { return .notFound(source) }
        if ["could not resolve host", "no such host", "network is unreachable", "error connecting", "internet connection appears to be offline"].contains(where: text.contains) {
            return .offline
        }
        return nil
    }

    static func network(_ error: URLError) -> WorkItemError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: .offline
        case .timedOut: .timedOut
        default: .failed(error.localizedDescription)
        }
    }
}

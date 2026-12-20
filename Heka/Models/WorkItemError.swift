import Foundation

enum WorkItemError: Error, Equatable, Sendable {
    case signedOut(WorkItemSource)
    case notFound(WorkItemSource)
    case rateLimited(retryAfter: TimeInterval?)
    case offline
    case timedOut
    case server(status: Int)
    case noRemote
    case unreadable(String)
    case failed(String)

    var isMuted: Bool {
        switch self {
        case .noRemote: true
        default: false
        }
    }

    var message: String {
        switch self {
        case .signedOut(let source):
            String(localized: "You’re not signed in to \(source.title). Run \(source == .github ? "gh" : "glab") auth login in a terminal, then refresh.")
        case .notFound(let source):
            String(localized: "\(source.title) can’t find this repository, or your account can’t see it. Check the project’s remote and your access.")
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
}

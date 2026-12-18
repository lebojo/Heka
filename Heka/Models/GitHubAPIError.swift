import Foundation

enum GitHubAPIError: LocalizedError, RateLimitReset, Equatable, Sendable {
    case cliMissing
    case notSignedIn(host: String)
    case unlistedHost(String)
    case cliOutdated(host: String)
    case tokenRejected(host: String)
    case ssoRequired(url: String?)
    case forbidden(message: String?)
    case rateLimited(resetsAt: Date?)
    case notFound(host: String)
    case noRemote
    case offline(host: String)
    case timedOut(host: String)
    case unreachable(host: String, reason: String)
    case graphQL(message: String)
    case server(status: Int, message: String?)
    case invalidHost(String)
    case tooLarge
    case unexpectedReply

    static func loginCommand(host: String) -> String {
        host == GitHubAPI.defaultHost ? "gh auth login" : "gh auth login --hostname \(host)"
    }

    var resetDate: Date? {
        if case .rateLimited(let date) = self { date } else { nil }
    }

    var errorDescription: String? {
        switch self {
        case .cliMissing:
            String(localized: GitHosting.github.missingCLIMessage)
        case .notSignedIn(let host):
            String(localized: "You’re not signed in to \(host). Run “\(Self.loginCommand(host: host))” in a terminal, then refresh.")
        case .unlistedHost(let host):
            String(localized: "Heka didn’t send your GitHub token to \(host), because the GitHub CLI isn’t signed in to that host. If it’s your GitHub Enterprise server, run “\(Self.loginCommand(host: host))” in a terminal, then refresh. Otherwise, check the project’s remote.")
        case .cliOutdated(let host):
            String(localized: "Heka didn’t send your GitHub token to \(host), because this version of the GitHub CLI can’t list the hosts it’s signed in to. Update gh, then refresh.")
        case .tokenRejected(let host):
            String(localized: "\(host) refused the GitHub CLI’s sign-in; it may have expired or been revoked. Run “\(Self.loginCommand(host: host))” in a terminal to sign in again.")
        case .ssoRequired(let url?):
            String(localized: "This organization requires single sign-on for your GitHub CLI token. Open \(url) to authorize it, then refresh.")
        case .ssoRequired(nil):
            String(localized: "This organization requires single sign-on for your GitHub CLI token. Authorize the token for the organization in your GitHub settings, then refresh.")
        case .forbidden(let message?):
            String(localized: "GitHub refused access: \(message)")
        case .forbidden(nil):
            String(localized: "GitHub refused access to this repository for your account.")
        case .rateLimited(let date?):
            String(localized: "GitHub’s rate limit is reached. It resets at \(date.formatted(date: .omitted, time: .shortened)).")
        case .rateLimited(nil):
            String(localized: "GitHub’s rate limit is reached. Try again in a few minutes.")
        case .notFound(let host):
            String(localized: "\(host) can’t find this repository, or your account can’t see it. Check the project’s remote and your access.")
        case .noRemote:
            String(localized: "This project has no GitHub remote.")
        case .offline(let host):
            String(localized: "Can’t reach \(host). Check your Internet connection, then refresh.")
        case .timedOut(let host):
            String(localized: "\(host) didn’t answer in time. Refresh to try again.")
        case .unreachable(let host, let reason):
            String(localized: "Couldn’t reach \(host): \(reason)")
        case .graphQL(let message):
            String(localized: "GitHub reported an error: \(message)")
        case .server(let status, let message?):
            String(localized: "GitHub answered with an error (HTTP \(status)): \(message)")
        case .server(let status, nil):
            String(localized: "GitHub answered with an error (HTTP \(status)). Refresh to try again later.")
        case .invalidHost(let host):
            String(localized: "“\(host)” isn’t a valid GitHub address.")
        case .tooLarge:
            String(localized: "GitHub’s reply is too large to read.")
        case .unexpectedReply:
            String(localized: "GitHub’s reply wasn’t in the expected format. Try again later, or check for a Heka update.")
        }
    }

    static func response(status: Int, headers: [String: String], body: Data, host: String, now: Date = .now) -> GitHubAPIError? {
        if (200..<300).contains(status) { return nil }
        let message = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["message"] as? String
        switch status {
        case 401:
            return .tokenRejected(host: host)
        case 403, 429:
            if let sso = headers["x-github-sso"], sso.contains("required") { return .ssoRequired(url: ssoURL(in: sso)) }
            if isRateLimited(status: status, headers: headers, message: message) { return .rateLimited(resetsAt: resetDate(headers, now: now)) }
            return .forbidden(message: message)
        case 404:
            return .notFound(host: host)
        default:
            return .server(status: status, message: message)
        }
    }

    static func graphQL(errors: [[String: Any]], headers: [String: String], host: String, now: Date = .now) -> GitHubAPIError {
        let types = errors.compactMap { $0["type"] as? String }
        if types.contains("RATE_LIMITED") { return .rateLimited(resetsAt: resetDate(headers, now: now)) }
        if errors.contains(where: { $0["type"] as? String == "NOT_FOUND" && ($0["path"] as? [Any])?.first as? String == "repository" }) { return .notFound(host: host) }
        let messages = errors.compactMap { $0["message"] as? String }
        if types.contains("FORBIDDEN"), messages.contains(where: { $0.contains("SAML") }) { return .ssoRequired(url: nil) }
        return .graphQL(message: messages.isEmpty ? String(localized: "no details were given.") : messages.joined(separator: " "))
    }

    static func network(_ error: URLError, host: String) -> GitHubAPIError {
        switch error.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: .offline(host: host)
        case .timedOut: .timedOut(host: host)
        default: .unreachable(host: host, reason: error.localizedDescription)
        }
    }

    private static func isRateLimited(status: Int, headers: [String: String], message: String?) -> Bool {
        status == 429 || headers["retry-after"] != nil || headers["x-ratelimit-remaining"] == "0"
            || message?.lowercased().contains("rate limit") == true
    }

    private static func resetDate(_ headers: [String: String], now: Date) -> Date? {
        if let seconds = headers["retry-after"].flatMap(TimeInterval.init), seconds >= 0, seconds < 31_536_000 { return now.addingTimeInterval(seconds) }
        if let epoch = headers["x-ratelimit-reset"].flatMap(TimeInterval.init), epoch > 0, epoch < 4_000_000_000 { return Date(timeIntervalSince1970: epoch) }
        return nil
    }

    private static func ssoURL(in header: String) -> String? {
        guard let range = header.range(of: "url=") else { return nil }
        let url = header[range.upperBound...].prefix { $0 != ";" && $0 != "," && !$0.isWhitespace }
        return url.hasPrefix("https://") ? String(url) : nil
    }
}

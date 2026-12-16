import Foundation

struct URLSessionBotTransport: BotTransport {
    private static let session = URLSession(configuration: .ephemeral)

    func send(_ request: URLRequest) async throws -> BotHTTPResponse {
        do {
            let (data, response) = try await Self.session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw BotConnectorError.failed(String(localized: "The server answered with something Heka can’t read.")) }
            return BotHTTPResponse(status: http.statusCode, data: data, retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init))
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .internationalRoamingOff:
                throw BotConnectorError.offline
            case .timedOut: throw BotConnectorError.failed(String(localized: "The service didn’t answer in time. Heka tries again."))
            default: throw BotConnectorError.failed(error.localizedDescription)
            }
        }
    }
}

final class URLSessionBotSocket: BotSocket, @unchecked Sendable {
    private let session = URLSession(configuration: .ephemeral)
    private let task: URLSessionWebSocketTask

    init(url: URL) {
        task = session.webSocketTask(with: url)
        task.resume()
    }

    func receive() async throws -> String {
        switch try await task.receive() {
        case .string(let text): text
        case .data(let data): String(decoding: data, as: UTF8.self)
        @unknown default: ""
        }
    }

    func send(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }
}

enum BotConnectors {
    @MainActor static func maker(secrets: any BotSecretStore, launcher: any AutomationLaunching) -> BotEngine.Maker {
        { bot, kind in
            let transport = URLSessionBotTransport()
            func secret(_ account: String, _ name: String) throws -> String {
                guard let value = try secrets.value(for: account), !value.isEmpty else { throw BotConnectorError.missingCredentials(name) }
                return value
            }
            switch kind {
            case .telegram:
                return TelegramConnector(token: try secret(BotSecret.telegramToken(bot.id), String(localized: "The Telegram bot token")), transport: transport)
            case .slack:
                return SlackConnector(botToken: try secret(BotSecret.slackBotToken(bot.id), String(localized: "The Slack bot token")),
                                      appToken: try secret(BotSecret.slackAppToken(bot.id), String(localized: "The Slack app-level token")),
                                      transport: transport, openSocket: { URLSessionBotSocket(url: $0) })
            case .linear:
                return LinearConnector(apiKey: try secret(BotSecret.linearAccount, String(localized: "The Linear API key")), trigger: bot.linear.trigger,
                                       transport: transport, now: { .now })
            case .github:
                guard let path = launcher.repository(of: bot.automation) else {
                    throw BotConnectorError.auth(String(localized: "The project of this bot was removed from Heka. Edit the bot to choose another project."))
                }
                guard let gh = GitInvoker.executable(named: "gh", at: path) else {
                    throw BotConnectorError.auth(String(localized: GitHosting.github.missingCLIMessage))
                }
                return GitHubConnector(trigger: bot.github.trigger) { arguments in
                    do {
                        return try await GitInvoker.run(gh, arguments, at: path, timeout: 30, limit: 2_097_152, readOnly: !arguments.contains("-f"))
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        throw gitHubError(error)
                    }
                }
            }
        }
    }

    static func gitHubError(_ error: Error) -> BotConnectorError {
        let message = error.localizedDescription
        let lowered = message.lowercased()
        if ["gh auth login", "bad credentials", "http 401", "authentication"].contains(where: lowered.contains) {
            return .auth(String(localized: "GitHub refused the sign-in of the gh tool. Run “gh auth login” in a terminal, then use Test Connection. \(message)"))
        }
        if lowered.contains("rate limit") { return .rateLimited(retryAfter: 300) }
        if ["could not resolve host", "error connecting", "no such host", "network is unreachable", "timed out"].contains(where: lowered.contains) { return .offline }
        return .failed(message)
    }
}

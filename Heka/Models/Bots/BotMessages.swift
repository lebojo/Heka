import Foundation

struct BotConversation: Hashable, Sendable {
    var kind: BotConnectorKind
    var channel: String
    var thread: String?

    var key: String { [kind.rawValue, channel, thread].compactMap { $0 }.joined(separator: "|") }
}

struct BotIncoming: Equatable, Sendable {
    var id: String
    var conversation: BotConversation
    var senderID: String
    var senderName: String
    var text: String
    var date: Date
    var url: String?
    var isDirect = false
}

struct BotPoll: Sendable {
    var messages: [BotIncoming] = []
    var cursor: String?
    var wait: TimeInterval = 0
}

enum BotConnectorError: LocalizedError, Equatable, Sendable {
    case missingCredentials(String)
    case auth(String)
    case rateLimited(retryAfter: TimeInterval)
    case offline
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials(let what): String(localized: "\(what) is missing. Open the bot, paste it and save.")
        case .auth(let reason): reason
        case .rateLimited(let seconds): String(localized: "Rate limited. Heka tries again in \(Int(seconds.rounded(.up))) seconds.")
        case .offline: String(localized: "No connection to the internet. Heka reconnects by itself when the Mac is back online.")
        case .failed(let reason): reason
        }
    }

    var stopsRetrying: Bool {
        switch self {
        case .missingCredentials, .auth: true
        case .rateLimited, .offline, .failed: false
        }
    }
}

protocol BotConnector: Sendable {
    var kind: BotConnectorKind { get }
    func poll(cursor: String?) async throws -> BotPoll
    func send(_ text: String, to conversation: BotConversation) async throws
    func test() async throws -> String
    func close() async
}

extension BotConnector {
    func close() async {}
}

struct BotHTTPResponse: Sendable {
    var status: Int
    var data: Data
    var retryAfter: TimeInterval?
}

protocol BotTransport: Sendable {
    func send(_ request: URLRequest) async throws -> BotHTTPResponse
}

protocol BotSocket: Sendable {
    func receive() async throws -> String
    func send(_ text: String) async throws
    func close()
}

protocol BotSecretStore: Sendable {
    func value(for account: String) throws -> String?
    func save(_ value: String, for account: String) throws
    func delete(_ account: String) throws
}

struct TypedBotSecrets: BotSecretStore {
    let stored: any BotSecretStore
    let typed: [String: String]

    func value(for account: String) throws -> String? {
        let secret = typed[account]?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let secret, !secret.isEmpty { return secret }
        return try stored.value(for: account)
    }

    func save(_ value: String, for account: String) throws {
        throw WorkspaceError(message: String(localized: "Testing a connection never saves credentials."))
    }

    func delete(_ account: String) throws {
        throw WorkspaceError(message: String(localized: "Testing a connection never deletes credentials."))
    }
}

enum BotSecret {
    static let linearAccount = "linear-api-key"

    static func account(_ name: String, bot: UUID) -> String { "\(name).\(bot.uuidString)" }
    static func telegramToken(_ bot: UUID) -> String { account("telegram-bot-token", bot: bot) }
    static func slackBotToken(_ bot: UUID) -> String { account("slack-bot-token", bot: bot) }
    static func slackAppToken(_ bot: UUID) -> String { account("slack-app-token", bot: bot) }

    static func accounts(of bot: UUID) -> [String] { [telegramToken(bot), slackBotToken(bot), slackAppToken(bot)] }
}

extension BotSecretStore {
    func saveTyped(_ typed: inout [String: String]) throws {
        for (account, value) in typed {
            let secret = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !secret.isEmpty else { continue }
            try save(secret, for: account)
            typed[account] = nil
        }
    }

    func stored(_ accounts: [String]) -> Set<String> {
        Set(accounts.filter { ((try? value(for: $0)) ?? nil) != nil })
    }
}

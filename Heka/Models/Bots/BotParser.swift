import Foundation

enum BotParser {
    static let marker = "<!-- heka-bot -->"

    struct SlackEnvelope: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case hello, disconnect(String), event(BotIncoming?), other }

        var id: String?
        var kind: Kind
    }

    private struct TelegramReply: Decodable {
        struct Update: Decodable {
            struct Message: Decodable {
                struct Sender: Decodable { var id: Int64; var first_name: String?; var username: String? }
                struct Chat: Decodable { var id: Int64; var type: String? }
                var message_id: Int64
                var from: Sender?
                var chat: Chat
                var date: TimeInterval
                var text: String?
                var message_thread_id: Int64?
                var is_topic_message: Bool?
            }
            var update_id: Int64
            var message: Message?
        }
        struct Parameters: Decodable { var retry_after: Double? }
        var ok: Bool
        var result: [Update]?
        var error_code: Int?
        var description: String?
        var parameters: Parameters?
    }

    static func telegram(_ data: Data) throws -> (messages: [BotIncoming], next: String?) {
        let reply = try decode(TelegramReply.self, from: data, service: "Telegram")
        try telegramCheck(reply.ok, code: reply.error_code, description: reply.description, retry: reply.parameters?.retry_after)
        let updates = reply.result ?? []
        let messages = updates.compactMap { update -> BotIncoming? in
            guard let message = update.message, let text = message.text, let sender = message.from else { return nil }
            return BotIncoming(id: "telegram:\(update.update_id)", conversation: BotConversation(kind: .telegram, channel: String(message.chat.id),
                                                                     thread: message.is_topic_message == true ? message.message_thread_id.map(String.init) : nil),
                               senderID: String(sender.id), senderName: sender.username.map { "@" + $0 } ?? sender.first_name ?? String(sender.id),
                               text: text, date: Date(timeIntervalSince1970: message.date),
                               isDirect: message.chat.type == "private")
        }
        return (messages, updates.map(\.update_id).max().map { String($0 + 1) })
    }

    static func telegramStatus(_ status: Int, data: Data, retryAfter: TimeInterval?) -> BotConnectorError? {
        guard !(200..<300).contains(status) else { return nil }
        let reply = try? JSONDecoder().decode(TelegramReply.self, from: data)
        do {
            try telegramCheck(false, code: reply?.error_code ?? status, description: reply?.description, retry: reply?.parameters?.retry_after ?? retryAfter)
        } catch { return error as? BotConnectorError }
        return nil
    }

    private static func telegramCheck(_ ok: Bool, code: Int?, description: String?, retry: Double?) throws {
        guard !ok else { return }
        let detail = description ?? ""
        switch code {
        case 401, 404:
            throw BotConnectorError.auth(String(localized: "Telegram refused the bot token (\(detail)). Create a new one with BotFather (/token), paste it in the bot and save."))
        case 409 where !detail.localizedCaseInsensitiveContains("webhook"):
            throw BotConnectorError.failed(String(localized: "Telegram says another request is reading this bot’s messages (\(detail)). Heka tries again; if it keeps happening, stop the other program using this bot token."))
        case 409:
            throw BotConnectorError.auth(String(localized: "Another program or a webhook is already reading this Telegram bot’s messages (\(detail)). Stop it, or use one bot token per Heka bot."))
        case 429:
            throw BotConnectorError.rateLimited(retryAfter: retry ?? 30)
        default:
            throw BotConnectorError.failed(String(localized: "Telegram answered with an error (\(code ?? 0)): \(detail)"))
        }
    }

    static func slack(_ text: String, botUserID: String? = nil) -> SlackEnvelope {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return SlackEnvelope(kind: .other) }
        let envelope = object["envelope_id"] as? String
        switch object["type"] as? String {
        case "hello": return SlackEnvelope(id: envelope, kind: .hello)
        case "disconnect": return SlackEnvelope(id: envelope, kind: .disconnect(object["reason"] as? String ?? ""))
        case "events_api":
            guard let payload = object["payload"] as? [String: Any], let event = payload["event"] as? [String: Any] else {
                return SlackEnvelope(id: envelope, kind: .event(nil))
            }
            return SlackEnvelope(id: envelope, kind: .event(slackMessage(event, id: payload["event_id"] as? String, botUserID: botUserID)))
        default: return SlackEnvelope(id: envelope, kind: .other)
        }
    }

    private static func slackMessage(_ event: [String: Any], id: String?, botUserID: String?) -> BotIncoming? {
        guard let type = event["type"] as? String, ["app_mention", "message"].contains(type),
              event["bot_id"] == nil, event["subtype"] == nil,
              let user = event["user"] as? String, let channel = event["channel"] as? String,
              var text = event["text"] as? String, let stamp = event["ts"] as? String else { return nil }
        if type == "message", event["channel_type"] as? String != "im" { return nil }
        text = text.replacingOccurrences(of: #"<@[A-Z0-9]+>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespaces)
        let thread = (event["thread_ts"] as? String) ?? (type == "app_mention" ? stamp : nil)
        return BotIncoming(id: "slack:" + (id ?? "\(channel)-\(stamp)"), conversation: BotConversation(kind: .slack, channel: channel, thread: thread),
                           senderID: user, senderName: user, text: text, date: Date(timeIntervalSince1970: Double(stamp) ?? 0),
                           isDirect: type == "message")
    }

    static func slackAPI(_ data: Data) throws -> [String: Any] {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw BotConnectorError.failed(String(localized: "Slack answered with something Heka can’t read."))
        }
        guard object["ok"] as? Bool == true else {
            let code = object["error"] as? String ?? "unknown"
            switch code {
            case "invalid_auth", "not_authed", "account_inactive", "token_revoked", "token_expired", "invalid_token":
                throw BotConnectorError.auth(String(localized: "Slack refused the token (\(code)). Copy the token again from your Slack app’s settings, paste it in the bot and save."))
            case "missing_scope", "not_allowed_token_type":
                throw BotConnectorError.auth(String(localized: "The Slack token lacks a permission (\(code)). Recreate the app from the manifest shown in the bot, then paste the new tokens."))
            case "ratelimited", "rate_limited":
                throw BotConnectorError.rateLimited(retryAfter: 30)
            default:
                throw BotConnectorError.failed(String(localized: "Slack answered with an error: \(code)."))
            }
        }
        return object
    }

    struct GitHubComment: Equatable, Sendable {
        var id: Int64
        var issue: String
        var login: String
        var body: String
        var date: Date
        var url: String?
    }

    static func gitHubComments(_ data: Data) throws -> [GitHubComment] {
        struct Raw: Decodable {
            struct User: Decodable { var login: String }
            var id: Int64
            var body: String?
            var user: User?
            var created_at: String
            var html_url: String?
            var issue_url: String
        }
        return try decode([Raw].self, from: data, service: "GitHub").compactMap { raw in
            guard let user = raw.user, let number = raw.issue_url.split(separator: "/").last, Int(number) != nil else { return nil }
            return GitHubComment(id: raw.id, issue: String(number), login: user.login, body: raw.body ?? "", date: date(raw.created_at) ?? .now, url: raw.html_url)
        }
    }

    static func gitHub(_ comments: [GitHubComment], trigger: String) -> [BotIncoming] {
        guard let expression = triggerExpression(trigger) else { return [] }
        return comments.sorted { $0.id < $1.id }.compactMap { comment in
            guard !comment.body.contains(marker), let request = strip(comment.body, with: expression) else { return nil }
            return BotIncoming(id: "github:\(comment.id)", conversation: BotConversation(kind: .github, channel: comment.issue),
                               senderID: comment.login, senderName: "@" + comment.login, text: request, date: comment.date, url: comment.url)
        }
    }

    static func linear(_ data: Data, trigger: String) throws -> (messages: [BotIncoming], latest: String?) {
        struct Reply: Decodable {
            struct Error: Decodable { var message: String; var extensions: Extensions? }
            struct Extensions: Decodable { var code: String? }
            struct Comment: Decodable {
                struct User: Decodable { var id: String; var name: String? }
                struct Issue: Decodable { var id: String; var identifier: String?; var url: String? }
                var id: String
                var body: String
                var createdAt: String
                var user: User?
                var issue: Issue?
            }
            struct Comments: Decodable { var nodes: [Comment] }
            struct Payload: Decodable { var comments: Comments? }
            var data: Payload?
            var errors: [Error]?
        }
        let reply = try decode(Reply.self, from: data, service: "Linear")
        if let error = reply.errors?.first {
            if error.extensions?.code == "AUTHENTICATION_ERROR" || error.message.localizedCaseInsensitiveContains("authentication") {
                throw BotConnectorError.auth(String(localized: "Linear refused the API key (\(error.message)). Create a new personal API key in Linear → Settings → API, paste it in the bot and save."))
            }
            if error.extensions?.code == "RATELIMITED" { throw BotConnectorError.rateLimited(retryAfter: 60) }
            throw BotConnectorError.failed(String(localized: "Linear answered with an error: \(error.message)"))
        }
        let nodes = (reply.data?.comments?.nodes ?? []).sorted { $0.createdAt < $1.createdAt }
        let expression = triggerExpression(trigger)
        let messages = nodes.compactMap { comment -> BotIncoming? in
            guard let user = comment.user, let issue = comment.issue, !comment.body.contains(marker), let expression,
                  let request = strip(comment.body, with: expression) else { return nil }
            return BotIncoming(id: "linear:\(comment.id)", conversation: BotConversation(kind: .linear, channel: issue.id),
                               senderID: user.id, senderName: user.name ?? user.id, text: request, date: date(comment.createdAt) ?? .now, url: issue.url)
        }
        return (messages, nodes.last?.createdAt)
    }

    static func stripTrigger(_ body: String, trigger: String) -> String? {
        triggerExpression(trigger).flatMap { strip(body, with: $0) }
    }

    static func triggerExpression(_ trigger: String) -> NSRegularExpression? {
        guard !trigger.isEmpty else { return nil }
        return try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: trigger) + #"(?![\p{L}\p{N}_-])"#, options: .caseInsensitive)
    }

    static func strip(_ body: String, with expression: NSRegularExpression) -> String? {
        let range = NSRange(body.startIndex..., in: body)
        guard expression.firstMatch(in: body, range: range) != nil else { return nil }
        let request = expression.stringByReplacingMatches(in: body, range: range, withTemplate: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return request.isEmpty ? nil : request
    }

    static func date(_ text: String) -> Date? {
        plainFormatter.date(from: text) ?? fractionalFormatter.date(from: text)
    }

    static func timestamp(_ date: Date) -> String { fractionalFormatter.string(from: date) }

    nonisolated(unsafe) private static let plainFormatter = ISO8601DateFormatter()

    nonisolated(unsafe) private static let fractionalFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data, service: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw BotConnectorError.failed(String(localized: "\(service) answered with something Heka can’t read.")) }
    }
}

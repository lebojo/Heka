import Foundation

enum BotHTTP {
    static func check(_ response: BotHTTPResponse, service: String) throws {
        switch response.status {
        case 200..<300: return
        case 401, 403:
            throw BotConnectorError.auth(String(localized: "\(service) refused the credentials (HTTP \(response.status)). Paste a new one in the bot and save."))
        case 429:
            throw BotConnectorError.rateLimited(retryAfter: response.retryAfter ?? 30)
        default:
            throw BotConnectorError.failed(String(localized: "\(service) answered with HTTP \(response.status). Heka tries again."))
        }
    }

    static func json(_ url: String, method: String = "POST", headers: [String: String], body: [String: Any]?, timeout: TimeInterval = 30) throws -> URLRequest {
        guard let url = URL(string: url) else { throw BotConnectorError.failed(String(localized: "Heka built an invalid web address for this request. Check the credentials of the bot for stray characters.")) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }
}

struct TelegramConnector: BotConnector {
    static let longPoll = 50

    let kind = BotConnectorKind.telegram
    let token: String
    let transport: any BotTransport

    func poll(cursor: String?) async throws -> BotPoll {
        var body: [String: Any] = ["timeout": Self.longPoll, "allowed_updates": ["message"]]
        if let offset = cursor.flatMap(Int64.init) { body["offset"] = offset }
        let response = try await call("getUpdates", body, timeout: TimeInterval(Self.longPoll + 15))
        let parsed = try BotParser.telegram(response.data)
        return BotPoll(messages: parsed.messages, cursor: parsed.next ?? cursor)
    }

    func send(_ text: String, to conversation: BotConversation) async throws {
        var body: [String: Any] = ["chat_id": conversation.channel, "text": text, "link_preview_options": ["is_disabled": true]]
        if let topic = conversation.thread.flatMap(Int64.init) { body["message_thread_id"] = topic }
        _ = try await call("sendMessage", body)
    }

    func test() async throws -> String {
        let response = try await call("getMe", [:])
        let object = try JSONSerialization.jsonObject(with: response.data) as? [String: Any]
        let name = (object?["result"] as? [String: Any])?["username"] as? String ?? "?"
        return String(localized: "Connected as @\(name).")
    }

    private func call(_ method: String, _ body: [String: Any], timeout: TimeInterval = 30) async throws -> BotHTTPResponse {
        let request = try BotHTTP.json("https://api.telegram.org/bot\(token)/\(method)", headers: [:], body: body, timeout: timeout)
        let response = try await transport.send(request)
        if let error = BotParser.telegramStatus(response.status, data: response.data, retryAfter: response.retryAfter) { throw error }
        return response
    }
}

actor SlackConnector: BotConnector {
    nonisolated let kind = BotConnectorKind.slack
    private let botToken: String
    private let appToken: String
    private let transport: any BotTransport
    private let openSocket: @Sendable (URL) async throws -> any BotSocket
    private var socket: (any BotSocket)?

    init(botToken: String, appToken: String, transport: any BotTransport, openSocket: @escaping @Sendable (URL) async throws -> any BotSocket) {
        self.botToken = botToken
        self.appToken = appToken
        self.transport = transport
        self.openSocket = openSocket
    }

    func poll(cursor: String?) async throws -> BotPoll {
        while true {
            let socket = try await connectedSocket()
            let text: String
            do {
                text = try await withTaskCancellationHandler { try await socket.receive() } onCancel: { socket.close() }
            } catch {
                disconnect()
                if Task.isCancelled { throw CancellationError() }
                throw BotConnectorError.failed(String(localized: "The connection to Slack was lost: \(error.localizedDescription)"))
            }
            let envelope = BotParser.slack(text)
            if let id = envelope.id { try? await socket.send(#"{"envelope_id":"\#(id)"}"#) }
            switch envelope.kind {
            case .hello: return BotPoll()
            case .disconnect(let reason):
                disconnect()
                if reason == "link_disabled" {
                    throw BotConnectorError.auth(String(localized: "Slack closed the connection because Socket Mode or the app is turned off. Turn Socket Mode on in your Slack app, then save the bot again."))
                }
            case .event(let message?): return BotPoll(messages: [message])
            case .event, .other: continue
            }
        }
    }

    func send(_ text: String, to conversation: BotConversation) async throws {
        var body: [String: Any] = ["channel": conversation.channel, "text": text, "unfurl_links": false]
        if let thread = conversation.thread { body["thread_ts"] = thread }
        _ = try await call("chat.postMessage", token: botToken, body: body)
    }

    func test() async throws -> String {
        let identity = try await call("auth.test", token: botToken, body: [:])
        _ = try await call("apps.connections.open", token: appToken, body: [:])
        return String(localized: "Connected to \(identity["team"] as? String ?? "Slack") as \(identity["user"] as? String ?? "the bot").")
    }

    func close() {
        disconnect()
    }

    private func disconnect() {
        socket?.close()
        socket = nil
    }

    private func connectedSocket() async throws -> any BotSocket {
        if let socket { return socket }
        let opened = try await call("apps.connections.open", token: appToken, body: [:])
        guard let address = (opened["url"] as? String).flatMap(URL.init(string:)) else {
            throw BotConnectorError.failed(String(localized: "Slack didn’t give a Socket Mode address. Check that Socket Mode is on in your Slack app."))
        }
        let created = try await openSocket(address)
        socket = created
        return created
    }

    private func call(_ method: String, token: String, body: [String: Any]) async throws -> [String: Any] {
        let request = try BotHTTP.json("https://slack.com/api/\(method)", headers: ["Authorization": "Bearer \(token)"], body: body)
        let response = try await transport.send(request)
        try BotHTTP.check(response, service: "Slack")
        return try BotParser.slackAPI(response.data)
    }
}

struct GitHubConnector: BotConnector {
    static let interval: TimeInterval = 60

    let kind = BotConnectorKind.github
    let trigger: String
    let gh: @Sendable ([String]) async throws -> Data

    func poll(cursor: String?) async throws -> BotPoll {
        let data = try await gh(["api", "repos/{owner}/{repo}/issues/comments?per_page=20&sort=created&direction=desc"])
        let comments = try BotParser.gitHubComments(data)
        let newest = comments.map(\.id).max() ?? 0
        guard let last = cursor.flatMap(Int64.init) else { return BotPoll(cursor: String(newest), wait: Self.interval) }
        let fresh = comments.filter { $0.id > last }
        return BotPoll(messages: BotParser.gitHub(fresh, trigger: trigger), cursor: String(max(newest, last)), wait: Self.interval)
    }

    func send(_ text: String, to conversation: BotConversation) async throws {
        guard Int(conversation.channel) != nil else { throw BotConnectorError.failed(String(localized: "Invalid issue number.")) }
        _ = try await gh(["api", "repos/{owner}/{repo}/issues/\(conversation.channel)/comments", "-f", "body=\(BotParser.marker)\n\(text)"])
    }

    func test() async throws -> String {
        let user = try await gh(["api", "user"])
        let repository = try await gh(["api", "repos/{owner}/{repo}"])
        let login = ((try? JSONSerialization.jsonObject(with: user)) as? [String: Any])?["login"] as? String ?? "?"
        let name = ((try? JSONSerialization.jsonObject(with: repository)) as? [String: Any])?["full_name"] as? String ?? "?"
        return String(localized: "Connected as \(login), watching \(name) for “\(trigger)”.")
    }
}

struct LinearConnector: BotConnector {
    static let interval: TimeInterval = 60
    static let query = """
    query Comments($since: DateTimeOrDuration!, $trigger: String!) {
      comments(first: 50, filter: { createdAt: { gt: $since }, body: { containsIgnoreCase: $trigger }, issue: { assignee: { isMe: { eq: true } } } }) {
        nodes { id body createdAt user { id name } issue { id identifier url } }
      }
    }
    """

    let kind = BotConnectorKind.linear
    let apiKey: String
    let trigger: String
    let transport: any BotTransport
    let now: @Sendable () -> Date

    func poll(cursor: String?) async throws -> BotPoll {
        guard let cursor else { return BotPoll(cursor: BotParser.timestamp(now()), wait: Self.interval) }
        let data = try await graphQL(Self.query, ["since": cursor, "trigger": trigger])
        let parsed = try BotParser.linear(data, trigger: trigger)
        return BotPoll(messages: parsed.messages, cursor: parsed.latest ?? cursor, wait: Self.interval)
    }

    func send(_ text: String, to conversation: BotConversation) async throws {
        let data = try await graphQL("mutation($issue: String!, $body: String!) { commentCreate(input: { issueId: $issue, body: $body }) { success } }",
                                     ["issue": conversation.channel, "body": "\(BotParser.marker)\n\(text)"])
        _ = try BotParser.linear(data, trigger: trigger)
    }

    func test() async throws -> String {
        let data = try await graphQL("{ viewer { name } }", [:])
        let viewer = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["data"] as? [String: Any]
        let name = (viewer?["viewer"] as? [String: Any])?["name"] as? String
        guard let name else { _ = try BotParser.linear(data, trigger: trigger); throw BotConnectorError.failed(String(localized: "Linear didn’t say who the key belongs to.")) }
        return String(localized: "Connected as \(name), watching issues assigned to you for “\(trigger)”.")
    }

    private func graphQL(_ query: String, _ variables: [String: Any]) async throws -> Data {
        let request = try BotHTTP.json("https://api.linear.app/graphql", headers: ["Authorization": apiKey], body: ["query": query, "variables": variables])
        let response = try await transport.send(request)
        if response.status == 400 || response.status == 401 { _ = try BotParser.linear(response.data, trigger: trigger) }
        try BotHTTP.check(response, service: "Linear")
        return response.data
    }
}

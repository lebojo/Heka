import Foundation

enum WorkItemHTTP {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    static let timeout: TimeInterval = 20

    private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout * 2
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    @concurrent static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request, delegate: RedirectRefusal())
            guard let response = response as? HTTPURLResponse else {
                throw WorkItemError.unreadable(String(localized: "the server didn’t answer over HTTP."))
            }
            return (data, response)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw WorkItemError.network(error)
        }
    }

    static func headers(of response: HTTPURLResponse) -> [String: String] {
        Dictionary(response.allHeaderFields.compactMap { key, value in
            (key as? String).flatMap { name in (value as? String).map { (name, $0) } }
        }, uniquingKeysWith: { first, _ in first })
    }

    static func checkedStatus(_ response: HTTPURLResponse, source: WorkItemSource, code: String?, hasMessage: Bool) -> WorkItemError? {
        let error = WorkItemError.http(status: response.statusCode, headers: headers(of: response), source: source, code: code)
        if case .server = error, hasMessage { return nil }
        return error
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        do { return try JSONDecoder().decode(type, from: data) }
        catch { throw WorkItemError.unreadable(error.localizedDescription) }
    }
}

enum LinearClient {
    static let endpoint = URL(string: "https://api.linear.app/graphql")!
    static let pageSize = 50
    static let cap = 200

    static let issuesQuery = """
    query($after: String) { viewer { assignedIssues(first: \(pageSize), after: $after, orderBy: updatedAt, \
    filter: { state: { type: { in: ["started", "unstarted"] } } }) { nodes { identifier title description url branchName \
    priority priorityLabel state { name } team { key name } labels(first: 5) { nodes { name } } } \
    pageInfo { hasNextPage endCursor } } } }
    """

    private struct Body: Encodable {
        let query: String
        let variables: [String: String?]
    }

    static func request(query: String, after cursor: String? = nil, apiKey: String) throws -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: WorkItemHTTP.timeout)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Body(query: query, variables: ["after": cursor]))
        return request
    }

    static func viewer(from data: Data, response: HTTPURLResponse) throws -> LinearIssues.Viewer {
        let decoded = try? JSONDecoder().decode(LinearIssues.self, from: data)
        let failure = decoded?.errors?.first
        if let error = WorkItemHTTP.checkedStatus(response, source: .linear, code: failure?.extensions?.code, hasMessage: failure != nil) { throw error }
        if let failure { throw WorkItemError.failed(failure.message ?? String(localized: "Linear reported an error without a message.")) }
        guard let viewer = decoded?.data?.viewer else {
            throw WorkItemError.unreadable(String(localized: "Linear’s answer has no viewer."))
        }
        return viewer
    }

    static func issues(apiKey: String, transport: WorkItemHTTP.Transport = WorkItemHTTP.send) async throws -> WorkItemPage {
        var items: [WorkItem] = []
        var cursor: String?
        repeat {
            let (data, response) = try await transport(request(query: issuesQuery, after: cursor, apiKey: apiKey))
            guard let connection = try viewer(from: data, response: response).assignedIssues else {
                throw WorkItemError.unreadable(String(localized: "Linear’s answer has no issue list."))
            }
            items += connection.nodes.compactMap(\.workItem)
            guard connection.pageInfo.hasNextPage, let next = connection.pageInfo.endCursor, next != cursor else {
                return WorkItemPage(items: items)
            }
            cursor = next
        } while items.count < cap
        return WorkItemPage(items: Array(items.prefix(cap)), isTruncated: true)
    }

    static func viewerName(apiKey: String, transport: WorkItemHTTP.Transport = WorkItemHTTP.send) async throws -> String {
        let (data, response) = try await transport(request(query: "query { viewer { name } }", apiKey: apiKey))
        return try viewer(from: data, response: response).name ?? ""
    }
}

struct JiraAccount: Equatable, Sendable {
    let site: URL
    let email: String
    let token: String

    init?(site: String, email: String, token: String) {
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let site = Self.site(site), !email.isEmpty, !token.isEmpty else { return nil }
        self.site = site
        self.email = email
        self.token = token
    }

    static func site(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let entered = URLComponents(string: trimmed.contains("://") ? trimmed : "https://" + trimmed),
              entered.scheme?.lowercased() == "https", let host = entered.host, host.contains("."), entered.user == nil else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = host.lowercased()
        components.port = entered.port
        return components.url
    }

    var authorization: String {
        "Basic " + Data("\(email):\(token)".utf8).base64EncodedString()
    }
}

enum JiraClient {
    static let pageSize = 50
    static let cap = 200
    static let query = "assignee = currentUser() AND statusCategory != Done ORDER BY updated DESC"

    static func request(_ path: String, query: [URLQueryItem] = [], account: JiraAccount) throws -> URLRequest {
        guard var components = URLComponents(url: account.site.appending(path: path), resolvingAgainstBaseURL: false) else {
            throw WorkItemError.failed(String(localized: "The Jira site address isn’t valid. Check it in Settings › Tasks."))
        }
        if !query.isEmpty { components.queryItems = query }
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else {
            throw WorkItemError.failed(String(localized: "The Jira site address isn’t valid. Check it in Settings › Tasks."))
        }
        var request = URLRequest(url: url, timeoutInterval: WorkItemHTTP.timeout)
        request.setValue(account.authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private struct Failure: Decodable {
        let errorMessages: [String]?
    }

    static func checked(_ data: Data, _ response: HTTPURLResponse) throws -> Data {
        if let error = WorkItemError.http(status: response.statusCode, headers: WorkItemHTTP.headers(of: response), source: .jira) {
            if case .server = error, let message = (try? JSONDecoder().decode(Failure.self, from: data))?.errorMessages?.first {
                throw WorkItemError.failed(message)
            }
            throw error
        }
        return data
    }

    static func issues(account: JiraAccount, transport: WorkItemHTTP.Transport = WorkItemHTTP.send) async throws -> WorkItemPage {
        var items: [WorkItem] = []
        var token: String?
        repeat {
            var query = [URLQueryItem(name: "jql", value: Self.query), URLQueryItem(name: "maxResults", value: String(pageSize)),
                         URLQueryItem(name: "fields", value: "summary,description,status,priority,labels,project")]
            if let token { query.append(URLQueryItem(name: "nextPageToken", value: token)) }
            let (data, response) = try await transport(request("rest/api/3/search/jql", query: query, account: account))
            let page = try WorkItemHTTP.decode(JiraIssues.self, from: checked(data, response))
            items += page.issues.map { $0.workItem(site: account.site) }
            guard page.isLast != true, !page.issues.isEmpty, let next = page.nextPageToken, next != token else {
                return WorkItemPage(items: items)
            }
            token = next
        } while items.count < cap
        return WorkItemPage(items: Array(items.prefix(cap)), isTruncated: true)
    }

    static func userName(account: JiraAccount, transport: WorkItemHTTP.Transport = WorkItemHTTP.send) async throws -> String {
        let (data, response) = try await transport(request("rest/api/3/myself", account: account))
        let user = try WorkItemHTTP.decode(JiraUser.self, from: checked(data, response))
        return user.displayName ?? user.emailAddress ?? account.email
    }
}

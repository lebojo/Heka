import Foundation
import Synchronization

actor GitHubAPI {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    typealias Executable = @Sendable (_ path: String) -> URL?

    enum Variable: Encodable, Equatable, Sendable {
        case string(String)
        case int(Int)
        case bool(Bool)

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .string(let value): try container.encode(value)
            case .int(let value): try container.encode(value)
            case .bool(let value): try container.encode(value)
            }
        }
    }

    struct Repository: Equatable, Sendable {
        let host: String
        let owner: String
        let name: String
    }

    private struct Body: Encodable {
        let query: String
        let variables: [String: Variable]
    }

    private final class SameHostRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(GitHubAPI.redirect(request, from: task.originalRequest?.url))
        }
    }

    static let defaultHost = "github.com"
    static let shared = GitHubAPI()
    static let defaultTimeout: TimeInterval = 20
    static let defaultLimit = 8_388_608

    private static let tokenTimeout: TimeInterval = 10
    private static let tokenLimit = 4_096
    private static let sshFailureLifetime: TimeInterval = 300
    private static let sshSuccessLifetime: TimeInterval = 3_600
    private static let resolvedSSHHosts = Mutex<[String: (host: String, expires: Date)]>([:])
    private static let errorsMarker = Data("\"errors\"".utf8)

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 90
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private let transport: Transport
    private let executable: Executable
    private let tokenLifetime: Duration
    private var tokens: [String: (value: String, readAt: ContinuousClock.Instant)] = [:]
    private var lookups: [String: Task<String, any Error>] = [:]

    init(transport: @escaping Transport = GitHubAPI.send, executable: @escaping Executable = { GitInvoker.executable(named: "gh", at: $0) },
         tokenLifetime: Duration = .seconds(300)) {
        self.tokenLifetime = tokenLifetime
        self.transport = transport
        self.executable = executable
    }

    func graphQL(_ query: String, variables: [String: Variable] = [:], host: String, at path: String,
                 timeout: TimeInterval = defaultTimeout, limit: Int = defaultLimit) async throws -> Data {
        let (data, error) = try await graphQL(query, variables: variables, host: host, at: path, keeping: nil, timeout: timeout, limit: limit)
        if let error { throw error }
        return data
    }

    func graphQL(_ query: String, variables: [String: Variable] = [:], host: String, at path: String, keeping root: String?,
                 timeout: TimeInterval = defaultTimeout, limit: Int = defaultLimit) async throws -> (data: Data, error: GitHubAPIError?) {
        let (data, response) = try await send(host: host, path: path, limit: limit) {
            try Self.graphQLRequest(query, variables: variables, host: host, token: $0, timeout: timeout)
        }
        guard data.range(of: Self.errorsMarker) != nil, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errors = object["errors"] as? [[String: Any]], !errors.isEmpty else { return (data, nil) }
        let error = GitHubAPIError.graphQL(errors: errors, headers: Self.headers(of: response), host: host)
        guard let root, Self.isPartial(object, errors: errors, root: root) else { throw error }
        return (data, error)
    }

    static func isPartial(_ reply: [String: Any], errors: [[String: Any]], root: String) -> Bool {
        guard (reply["data"] as? [String: Any])?[root] is [String: Any] else { return false }
        return errors.allSatisfy { (($0["path"] as? [Any])?.count ?? 0) > 1 && ($0["path"] as? [Any])?.first as? String == root }
    }

    func rest(_ endpoint: String, query: [URLQueryItem] = [], host: String, at path: String,
              timeout: TimeInterval = defaultTimeout, limit: Int = defaultLimit) async throws -> Data {
        try await send(host: host, path: path, limit: limit) {
            try Self.restRequest(endpoint, query: query, host: host, token: $0, timeout: timeout)
        }.data
    }

    func token(host: String, at path: String, refreshing: Bool = false) async throws -> String {
        guard Self.isValid(host: host) else { throw GitHubAPIError.invalidHost(host) }
        let key = Self.scope(of: path) + "|" + host.lowercased()
        if refreshing { tokens[key] = nil }
        if let cached = tokens[key], cached.readAt.duration(to: .now) < tokenLifetime { return cached.value }
        let joined = lookups[key]
        let lookup = joined ?? Task { [gh = executable(path)] in try await Self.readToken(host: host, at: path, gh: gh) }
        if joined == nil { lookups[key] = lookup }
        defer { if joined == nil { lookups[key] = nil } }
        let token = try await lookup.value
        tokens[key] = (token, .now)
        try Task.checkCancellation()
        return token
    }

    private func send(host: String, path: String, limit: Int, request: (String) throws -> URLRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        var refreshing = false
        while true {
            let credential = try await token(host: host, at: path, refreshing: refreshing)
            let (data, response) = try await perform(try request(credential), host: host)
            if response.statusCode == 401, !refreshing {
                refreshing = true
                continue
            }
            if let error = GitHubAPIError.response(status: response.statusCode, headers: Self.headers(of: response), body: data, host: host) { throw error }
            guard data.count <= limit else { throw GitHubAPIError.tooLarge }
            return (data, response)
        }
    }

    private func perform(_ request: URLRequest, host: String) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await transport(request)
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw GitHubAPIError.network(error, host: host)
        }
    }

    @concurrent static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: SameHostRedirects())
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    private static func readToken(host: String, at path: String, gh: URL?) async throws -> String {
        guard let gh else { throw GitHubAPIError.cliMissing }
        if !isGitHubDotCom(host) { try await requireListed(host, at: path, gh: gh) }
        let output: Data
        do {
            output = try await GitInvoker.read(gh, ["auth", "token", "--hostname", host], at: path, timeout: tokenTimeout, limit: tokenLimit)
        } catch let error as ReadCommandError where error.status != nil && isSignedOut(error.message) {
            throw GitHubAPIError.notSignedIn(host: host)
        }
        let token = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.allSatisfy({ $0.isASCII && !$0.isWhitespace && !$0.isNewline }) else { throw GitHubAPIError.notSignedIn(host: host) }
        return token
    }

    static func isGitHubDotCom(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == defaultHost || host.hasSuffix(".ghe.com")
    }

    private static func requireListed(_ host: String, at path: String, gh: URL) async throws {
        let output: Data
        do {
            output = try await GitInvoker.read(gh, ["auth", "status", "--json", "hosts", "--hostname", host], at: path, timeout: tokenTimeout, limit: 65_536)
        } catch let error as ReadCommandError where error.status != nil {
            throw error.message.contains("--json") ? GitHubAPIError.cliOutdated(host: host) : GitHubAPIError.unlistedHost(host)
        }
        guard knowsHost(host, inAuthStatus: output) else { throw GitHubAPIError.unlistedHost(host) }
    }

    static func knowsHost(_ host: String, inAuthStatus output: Data) -> Bool {
        let hosts = (try? JSONSerialization.jsonObject(with: output) as? [String: Any])?["hosts"] as? [String: Any]
        return hosts?.keys.contains { $0.caseInsensitiveCompare(host) == .orderedSame } ?? false
    }

    private static func isSignedOut(_ message: String) -> Bool {
        let text = message.lowercased()
        return ["no oauth token", "auth login", "not logged in"].contains(where: text.contains)
    }

    private static func scope(of path: String) -> String {
        switch GitInvoker.routing.placement(ofHostPath: path) {
        case .host: "host"
        case .environment(let id): id.uuidString
        case .unroutable: "unroutable"
        }
    }

    static func isValid(host: String) -> Bool {
        guard let first = host.first, first.isLetter || first.isNumber else { return false }
        return host.count <= 253 && host.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
    }

    static func url(host: String, endpoint: String, query: [URLQueryItem] = []) throws -> URL {
        guard isValid(host: host) else { throw GitHubAPIError.invalidHost(host) }
        let host = host.lowercased()
        var components = URLComponents()
        components.scheme = "https"
        if host == defaultHost {
            components.host = "api.github.com"
            components.path = "/" + endpoint
        } else if host.hasSuffix(".ghe.com") {
            components.host = "api." + host
            components.path = "/" + endpoint
        } else {
            components.host = host
            components.path = endpoint == "graphql" ? "/api/graphql" : "/api/v3/" + endpoint
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw GitHubAPIError.invalidHost(host) }
        return url
    }

    static func graphQLRequest(_ query: String, variables: [String: Variable], host: String, token: String,
                                           timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: try url(host: host, endpoint: "graphql"), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(Body(query: query, variables: variables))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return authorized(request, token: token)
    }

    static func restRequest(_ endpoint: String, query: [URLQueryItem], host: String, token: String,
                                        timeout: TimeInterval) throws -> URLRequest {
        var request = URLRequest(url: try url(host: host, endpoint: endpoint, query: query), timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return authorized(request, token: token)
    }

    static func headers(of response: HTTPURLResponse) -> [String: String] {
        Dictionary(response.allHeaderFields.compactMap { key, value in
            (key as? String).flatMap { name in (value as? String).map { (name.lowercased(), $0) } }
        }, uniquingKeysWith: { first, _ in first })
    }

    static func redirect(_ request: URLRequest, from original: URL?) -> URLRequest? {
        guard request.url?.scheme == "https", let host = original?.host()?.lowercased(), request.url?.host()?.lowercased() == host else { return nil }
        return request
    }

    static func host(of repository: RemoteRepository) -> String {
        URL(string: repository.url)?.host()?.lowercased() ?? defaultHost
    }

    static func apiHost(of address: RemoteWebAddress, host: String? = nil) -> String {
        let host = host ?? address.host
        return host.lowercased() == "ssh.github.com" ? defaultHost : host
    }

    @concurrent static func repository(at path: String) async throws -> Repository {
        let configuration = try await GitFilterGuard.shared.configuration(at: path)
        guard let url = configuration.remotes.primaryURL, let address = RemoteWebAddress(remoteURL: url) else { throw GitHubAPIError.noRemote }
        let segments = address.path.split(separator: "/")
        guard segments.count >= 2 else { throw GitHubAPIError.noRemote }
        return Repository(host: await host(of: address, remoteURL: url, at: path), owner: String(segments[0]), name: String(segments[1]))
    }

    @concurrent static func host(of address: RemoteWebAddress, remoteURL: String, at path: String, ssh override: URL? = nil) async -> String {
        guard isSSH(remoteURL) else { return apiHost(of: address) }
        return apiHost(of: address, host: await sshHostname(address.host, at: path, ssh: override))
    }

    static func isSSH(_ remoteURL: String) -> Bool {
        let value = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.contains("://") else { return true }
        return ["ssh://", "git+ssh://", "ssh+git://"].contains { value.hasPrefix($0) }
    }

    static func hostname(inSSHConfiguration output: Data) -> String? {
        let line = String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline).first { $0.hasPrefix("hostname ") }
        let name = line.map { $0.dropFirst("hostname ".count).trimmingCharacters(in: .whitespaces).lowercased() }
        return name.flatMap { isValid(host: $0) ? $0 : nil }
    }

    private static func sshHostname(_ alias: String, at path: String, ssh override: URL?) async -> String {
        let key = scope(of: path) + "|" + alias.lowercased()
        if let known = resolvedSSHHosts.withLock({ $0[key] }), known.expires > .now { return known.host }
        guard isValid(host: alias), let ssh = override ?? GitInvoker.executable(named: "ssh", at: path) else { return alias }
        let resolved: String?
        do {
            let output = try await GitInvoker.read(ssh, ["-G", alias], at: path, timeout: tokenTimeout, limit: 65_536)
            resolved = hostname(inSSHConfiguration: output)
        } catch is CancellationError {
            return alias
        } catch {
            resolved = nil
        }
        resolvedSSHHosts.withLock { $0[key] = (resolved ?? alias, Date.now.addingTimeInterval(resolved == nil ? sshFailureLifetime : sshSuccessLifetime)) }
        return resolved ?? alias
    }

    private static func authorized(_ request: URLRequest, token: String) -> URLRequest {
        var request = request
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("Heka", forHTTPHeaderField: "User-Agent")
        return request
    }
}

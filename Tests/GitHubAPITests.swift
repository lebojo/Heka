import Foundation
import Synchronization

final class FakeGitHub: Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        var failure: URLError.Code?

        init(status: Int = 200, headers: [String: String] = [:], body: String = "", failure: URLError.Code? = nil) {
            self.status = status
            self.headers = headers
            self.body = Data(body.utf8)
            self.failure = failure
        }
    }

    private let received = Mutex<[URLRequest]>([])
    private let handler: @Sendable (URLRequest, Int) -> Reply

    init(_ handler: @escaping @Sendable (URLRequest, Int) -> Reply) {
        self.handler = handler
    }

    var requests: [URLRequest] { received.withLock { $0 } }

    func transport() -> GitHubAPI.Transport {
        { [self] request in
            let index = received.withLock { requests -> Int in
                requests.append(request)
                return requests.count - 1
            }
            let reply = handler(request, index)
            if let failure = reply.failure { throw URLError(failure) }
            return (reply.body, HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers)!)
        }
    }
}

extension URLRequest {
    var jsonBody: [String: Any] { (httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:] }
    var variables: [String: Any] { jsonBody["variables"] as? [String: Any] ?? [:] }
    var query: String { jsonBody["query"] as? String ?? "" }
}

enum GitHubAPITests {
    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: "Tests/fixtures/github/\(name)"))
    }

    static func fakeGH(in root: URL, name: String = "fake-gh-token") throws -> (executable: URL, calls: URL) {
        let executable = root.appendingPathComponent(name)
        let script = #"""
        #!/usr/bin/python3
        import sys,json,pathlib
        args=sys.argv[1:]
        if args[:2] == ['auth','status']:
            if args[5] == 'old.example.com': print('unknown flag: --json',file=sys.stderr);sys.exit(1)
            print(json.dumps({'hosts': {} if args[5] == 'unknown.example.com' else {args[5]: [{'state': 'success'}]}}));sys.exit(0)
        calls=pathlib.Path(__file__).with_suffix('.calls')
        with open(calls,'a') as f: f.write(json.dumps(args)+'\n')
        count=len(calls.read_text().splitlines())
        if args[:2] != ['auth','token']: sys.exit(2)
        host=args[3]
        if host == 'signedout.example.com':
            print('no oauth token found for ' + host,file=sys.stderr);sys.exit(1)
        if host == 'broken.example.com':
            print('keychain is locked',file=sys.stderr);sys.exit(1)
        print('token-%d' % count)
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return (executable, executable.appendingPathExtension("calls"))
    }

    static func makeAPI(_ fake: FakeGitHub, gh: URL?) -> GitHubAPI {
        GitHubAPI(transport: fake.transport(), executable: { _ in gh })
    }

    static func calls(_ url: URL) -> [[String]] {
        ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) }
    }

    static func run(root: URL) async throws {
        let directory = root.appendingPathComponent("github-api", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try requests()
        try await tokens(root: directory)
        try await retries(root: directory)
        try await failures(root: directory)
        try errorMapping()
        try redirects()
        try await mapping(root: directory)
        try await sshAliases(root: directory)
        try await forks(root: directory)
    }

    private static func link(_ host: String, _ endpoint: String, _ query: [URLQueryItem] = []) -> String? {
        try? GitHubAPI.url(host: host, endpoint: endpoint, query: query).absoluteString
    }

    private static func requests() throws {
        let require = CoreTests.require
        try require(link("github.com", "graphql") == "https://api.github.com/graphql"
                    && link("GitHub.com", "repos/o/r/actions/runs", [URLQueryItem(name: "head_sha", value: "abc")])
                    == "https://api.github.com/repos/o/r/actions/runs?head_sha=abc", "github.com goes to api.github.com")
        try require(link("ghe.example.com", "graphql") == "https://ghe.example.com/api/graphql"
                    && link("ghe.example.com", "repos/o/r/issues/events") == "https://ghe.example.com/api/v3/repos/o/r/issues/events",
                    "Enterprise hosts use /api/v3 and /api/graphql")
        try require(link("octo.ghe.com", "graphql") == "https://api.octo.ghe.com/graphql", "ghe.com tenants use their api. host")
        for host in ["", "-evil.com", "a b.com", "evil.com/path", "evil.com:8080@x", "ex\u{e9}.com", ".x"] {
            try require((try? GitHubAPI.url(host: host, endpoint: "graphql")) == nil, "Host “\(host)” is refused")
        }
        let graphQL = try GitHubAPI.graphQLRequest("query { a }", variables: ["n": .int(42), "s": .string("x"), "b": .bool(true)], host: "github.com", token: "secret", timeout: 20)
        try require(graphQL.httpMethod == "POST" && graphQL.value(forHTTPHeaderField: "Authorization") == "Bearer secret"
                    && graphQL.value(forHTTPHeaderField: "User-Agent") == "Heka" && graphQL.value(forHTTPHeaderField: "Content-Type") == "application/json"
                    && graphQL.timeoutInterval == 20 && graphQL.url?.scheme == "https", "GraphQL request carries the token, agent and JSON")
        let variables = graphQL.variables
        try require(graphQL.query == "query { a }" && variables["n"] as? Int == 42 && variables["s"] as? String == "x" && variables["b"] as? Bool == true,
                    "GraphQL variables keep their JSON types")
        let rest = try GitHubAPI.restRequest("repos/o/r/issues/events", query: [], host: "github.com", token: "secret", timeout: 30)
        try require(rest.httpMethod == "GET" && rest.httpBody == nil && rest.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json"
                    && rest.value(forHTTPHeaderField: "X-GitHub-Api-Version") == "2022-11-28", "REST request is a plain GET")
        try require(GitHubAPI.host(of: RemoteRepository(nameWithOwner: "a/b", url: "https://GHE.example.com/a/b", description: nil)) == "ghe.example.com"
                    && GitHubAPI.host(of: RemoteRepository(nameWithOwner: "a/b", url: "not a url", description: nil)) == "github.com", "Host of a repository")
        print("PASS GitHub API request building")
    }

    private static func tokens(root: URL) async throws {
        let require = CoreTests.require
        let (gh, callsURL) = try fakeGH(in: root)
        let path = root.path
        let fake = FakeGitHub { _, _ in .init(body: "{}") }
        let api = makeAPI(fake, gh: gh)
        let first = try await api.token(host: "github.com", at: path)
        let second = try await api.token(host: "GitHub.com", at: path)
        try require(first == "token-1" && second == "token-1" && calls(callsURL) == [["auth", "token", "--hostname", "github.com"]], "A token is read once per host and kept in memory")
        let enterprise = try await api.token(host: "ghe.example.com", at: path)
        try require(enterprise == "token-2" && calls(callsURL).last == ["auth", "token", "--hostname", "ghe.example.com"], "Each host has its own token")
        let renewed = try await api.token(host: "github.com", at: path, refreshing: true)
        try require(renewed == "token-3", "A refresh reads the token again")
        let shortLived = GitHubAPI(transport: fake.transport(), executable: { _ in gh }, tokenLifetime: .zero)
        let reread = [try await shortLived.token(host: "short.example.com", at: path), try await shortLived.token(host: "short.example.com", at: path)]
        try require(reread[0] != reread[1], "A token older than its lifetime is read again, so switching gh accounts is noticed")
        let concurrent = GitHubAPI(transport: fake.transport(), executable: { _ in gh })
        let before = calls(callsURL).count
        let all = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<8 { group.addTask { try await concurrent.token(host: "parallel.example.com", at: path) } }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        try require(Set(all).count == 1 && calls(callsURL).count == before + 1, "Simultaneous requests share one gh call")
        do { _ = try await api.token(host: "signedout.example.com", at: path); throw WorkspaceError(message: "FAIL: signed out host") }
        catch let error as GitHubAPIError {
            try require(error == .notSignedIn(host: "signedout.example.com")
                        && error.errorDescription?.contains("gh auth login --hostname signedout.example.com") == true, "gh without a token means not signed in, with the host to log in to")
        }
        do { _ = try await api.token(host: "unknown.example.com", at: path); throw WorkspaceError(message: "FAIL: host gh doesn't list") }
        catch let error as GitHubAPIError {
            try require(error == .unlistedHost("unknown.example.com") && !calls(callsURL).contains { $0.contains("unknown.example.com") }
                        && error.errorDescription?.contains("didn’t send your GitHub token to unknown.example.com") == true,
                        "No token is asked for a host gh doesn't list, so GH_ENTERPRISE_TOKEN never goes to an arbitrary remote, and the warning says why")
        }
        do { _ = try await api.token(host: "old.example.com", at: path); throw WorkspaceError(message: "FAIL: outdated gh") }
        catch let error as GitHubAPIError {
            try require(error == .cliOutdated(host: "old.example.com") && !calls(callsURL).contains { $0.contains("old.example.com") }, "A gh too old to list its hosts gets its own warning")
        }
        try require(GitHubAPI.knowsHost("GHE.example.com", inAuthStatus: Data(#"{"hosts":{"ghe.example.com":[]}}"#.utf8))
                    && !GitHubAPI.knowsHost("a.test", inAuthStatus: Data(#"{"hosts":{}}"#.utf8)) && !GitHubAPI.knowsHost("a.test", inAuthStatus: Data("nope".utf8))
                    && GitHubAPI.isGitHubDotCom("octo.ghe.com") && !GitHubAPI.isGitHubDotCom("evilghe.com"), "Read the hosts gh auth status lists")
        do { _ = try await api.token(host: "broken.example.com", at: path); throw WorkspaceError(message: "FAIL: broken gh") }
        catch let error as ReadCommandError { try require(error.message.contains("keychain is locked"), "Other gh failures show gh's own message") }
        let missing = GitHubAPI(transport: fake.transport(), executable: { _ in nil })
        do { _ = try await missing.token(host: "github.com", at: path); throw WorkspaceError(message: "FAIL: missing gh") }
        catch let error as GitHubAPIError { try require(error == .cliMissing && error.errorDescription?.contains("Install gh") == true, "Missing gh has its own message") }
        do { _ = try await api.token(host: "bad host", at: path); throw WorkspaceError(message: "FAIL: invalid host") }
        catch let error as GitHubAPIError { try require(error == .invalidHost("bad host"), "An invalid host never reaches gh") }
        try require(calls(callsURL).allSatisfy { !$0.contains("bad host") }, "gh was not called for an invalid host")
        print("PASS GitHub token lookup and cache")
    }

    private static func retries(root: URL) async throws {
        let require = CoreTests.require
        let (gh, _) = try fakeGH(in: root, name: "fake-gh-retry")
        let expired = FakeGitHub { request, _ in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer token-1" ? .init(status: 401, body: #"{"message":"Bad credentials"}"#) : .init(body: #"{"ok":true}"#)
        }
        let renewed = makeAPI(expired, gh: gh)
        let data = try await renewed.rest("user", host: "github.com", at: root.path)
        try require(String(decoding: data, as: UTF8.self) == #"{"ok":true}"# && expired.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer token-1", "Bearer token-2"],
                    "A 401 drops the cached token, reads it again and retries once")
        _ = try await renewed.rest("user", host: "github.com", at: root.path)
        try require(expired.requests.count == 3 && expired.requests.last?.value(forHTTPHeaderField: "Authorization") == "Bearer token-2", "The renewed token is cached")
        let (gh2, _) = try fakeGH(in: root, name: "fake-gh-revoked")
        let revoked = FakeGitHub { _, _ in .init(status: 401, body: #"{"message":"Bad credentials"}"#) }
        do { _ = try await makeAPI(revoked, gh: gh2).rest("user", host: "ghe.example.com", at: root.path); throw WorkspaceError(message: "FAIL: revoked token") }
        catch let error as GitHubAPIError {
            try require(error == .tokenRejected(host: "ghe.example.com") && revoked.requests.count == 2
                        && error.errorDescription?.contains("gh auth login --hostname ghe.example.com") == true && error.errorDescription?.contains("token-") == false,
                        "A second 401 reports the rejected sign-in after one retry, without the token")
        }
        print("PASS GitHub 401 retry")
    }

    private static func failures(root: URL) async throws {
        let require = CoreTests.require
        let (gh, _) = try fakeGH(in: root, name: "fake-gh-failures")
        func failure(_ reply: FakeGitHub.Reply) async -> (any Error)? {
            do { _ = try await makeAPI(FakeGitHub { _, _ in reply }, gh: gh).graphQL("query { a }", host: "github.com", at: root.path); return nil }
            catch { return error }
        }
        let offline = await failure(.init(failure: .notConnectedToInternet)) as? GitHubAPIError
        let timeout = await failure(.init(failure: .timedOut)) as? GitHubAPIError
        let tls = await failure(.init(failure: .secureConnectionFailed)) as? GitHubAPIError
        let unknownHost = await failure(.init(failure: .cannotFindHost)) as? GitHubAPIError
        try require(offline == .offline(host: "github.com") && timeout == .timedOut(host: "github.com") && offline?.errorDescription?.contains("Internet") == true
                    && timeout?.errorDescription?.contains("in time") == true, "Offline and timeout have their own messages")
        if case .unreachable(let host, _)? = tls { try require(host == "github.com", "Other network failures name the host") } else { throw WorkspaceError(message: "FAIL: tls failure") }
        if case .unreachable(let host, _)? = unknownHost { try require(host == "github.com", "An unknown host is not reported as being offline") } else { throw WorkspaceError(message: "FAIL: unknown host") }
        let cancelled = await failure(.init(failure: .cancelled))
        try require(cancelled is CancellationError, "A cancelled request reports nothing")
        let saml = await failure(.init(body: #"{"data":null,"errors":[{"type":"FORBIDDEN","message":"Resource protected by organization SAML enforcement."}]}"#)) as? GitHubAPIError
        try require(saml == .ssoRequired(url: nil), "A GraphQL SAML refusal asks to authorize the token")
        let graphQL = await failure(.init(body: #"{"data":null,"errors":[{"type":"INVALID","message":"Field 'x' doesn't exist on type 'Query'"}]}"#)) as? GitHubAPIError
        try require(graphQL == .graphQL(message: "Field 'x' doesn't exist on type 'Query'")
                    && graphQL?.errorDescription?.contains("doesn't exist") == true, "GraphQL errors show GitHub's message")
        let notFound = await failure(.init(body: String(decoding: try fixture("graphql-not-found.json"), as: UTF8.self))) as? GitHubAPIError
        try require(notFound == .notFound(host: "github.com"), "A GraphQL NOT_FOUND is a missing repository")
        let limited = await failure(.init(headers: ["X-RateLimit-Reset": "4000000"], body: #"{"errors":[{"type":"RATE_LIMITED","message":"API rate limit exceeded"}]}"#)) as? GitHubAPIError
        try require(limited == .rateLimited(resetsAt: Date(timeIntervalSince1970: 4_000_000)), "A GraphQL rate limit reads the reset time")
        let capped = FakeGitHub { _, _ in .init(body: String(repeating: "x", count: 100)) }
        do { _ = try await makeAPI(capped, gh: gh).graphQL("query { a }", host: "github.com", at: root.path, limit: 10); throw WorkspaceError(message: "FAIL: size cap") }
        catch let error as GitHubAPIError { try require(error == .tooLarge, "A reply over the cap is refused") }
        let redirected = await failure(.init(status: 301, headers: ["Location": "https://elsewhere.example.com/graphql"], body: #"{"message":"Moved Permanently"}"#)) as? GitHubAPIError
        try require(redirected == .server(status: 301, message: "Moved Permanently"), "A refused redirect is reported, not followed")
        print("PASS GitHub request failures")
    }

    private static func errorMapping() throws {
        let require = CoreTests.require
        let now = Date(timeIntervalSince1970: 1_000_000)
        func map(_ status: Int, _ headers: [String: String] = [:], _ body: String = "{}", host: String = "github.com") -> GitHubAPIError? {
            GitHubAPIError.response(status: status, headers: headers, body: Data(body.utf8), host: host, now: now)
        }
        try require(map(200) == nil && map(204) == nil, "Success is not an error")
        try require(map(401) == .tokenRejected(host: "github.com"), "401 is a rejected token")
        let sso = map(403, ["x-github-sso": "required; url=https://github.com/orgs/acme/sso?authorization_request=ABC"])
        try require(sso == .ssoRequired(url: "https://github.com/orgs/acme/sso?authorization_request=ABC")
                    && sso?.errorDescription?.contains("https://github.com/orgs/acme/sso?authorization_request=ABC") == true, "403 with X-GitHub-SSO asks to authorize the token, with the link")
        try require(map(403, ["x-github-sso": "required"]) == .ssoRequired(url: nil) && map(403, ["x-github-sso": "required; url=http://insecure.example.com"]) == .ssoRequired(url: nil),
                    "SSO without a safe link still explains what to do")
        try require(map(403, ["x-ratelimit-remaining": "0", "x-ratelimit-reset": "1000600"]) == .rateLimited(resetsAt: Date(timeIntervalSince1970: 1_000_600)),
                    "A primary rate limit says when it resets")
        try require(map(403, ["retry-after": "60"], #"{"message":"You have exceeded a secondary rate limit."}"#) == .rateLimited(resetsAt: now.addingTimeInterval(60))
                    && map(429, [:]) == .rateLimited(resetsAt: nil)
                    && map(403, [:], #"{"message":"API rate limit exceeded for user ID 1."}"#) == .rateLimited(resetsAt: nil), "Secondary limits use Retry-After")
        try require(map(429, ["retry-after": "30"])?.errorDescription?.contains("resets at") == true && map(429)?.errorDescription?.contains("few minutes") == true, "Rate limit messages")
        try require(map(403, [:], #"{"message":"Resource not accessible by personal access token"}"#) == .forbidden(message: "Resource not accessible by personal access token")
                    && map(403)?.errorDescription?.contains("refused access") == true, "A plain 403 shows GitHub's reason")
        try require(map(404, host: "ghe.example.com") == .notFound(host: "ghe.example.com")
                    && map(404)?.errorDescription?.contains("can’t see it") == true, "404 means not found or no access")
        try require(map(500, [:], #"{"message":"Server Error"}"#) == .server(status: 500, message: "Server Error")
                    && map(502, [:], "<html>")?.errorDescription?.contains("502") == true, "Server errors show the status")
        let errors: [[String: Any]] = [["type": "NOT_FOUND", "path": ["repository"], "message": "Could not resolve"]]
        try require(GitHubAPIError.graphQL(errors: errors, headers: [:], host: "github.com") == .notFound(host: "github.com")
                    && GitHubAPIError.graphQL(errors: [["message": "A"], ["message": "B"]], headers: [:], host: "github.com") == .graphQL(message: "A B"),
                    "GraphQL errors map by type, else show every message")
        try require(GitHubAPIError.graphQL(errors: [["type": "NOT_FOUND", "path": ["addPullRequestReviewThreadReply"], "message": "Could not resolve to a node"]], headers: [:], host: "github.com")
                    == .graphQL(message: "Could not resolve to a node"), "A missing node is not reported as a missing repository")
        try require(GitHubAPIError.unexpectedReply.errorDescription?.contains("expected format") == true && GitHubAPIError.noRemote.errorDescription?.contains("no GitHub remote") == true,
                    "Reply and remote messages")
        let workItems = GitHubAPIError.rateLimited(resetsAt: Date().addingTimeInterval(120)).workItemError(isDefaultHost: true)
        if case .rateLimited(let delay?) = workItems { try require(delay > 100 && delay <= 120, "Work items get the delay until the reset") } else { throw WorkspaceError(message: "FAIL: work item rate limit") }
        try require(GitHubAPIError.notSignedIn(host: "github.com").workItemError(isDefaultHost: true) == .signedOut(.github)
                    && GitHubAPIError.notFound(host: "github.com").workItemError(isDefaultHost: true) == .notFound(.github)
                    && GitHubAPIError.offline(host: "github.com").workItemError(isDefaultHost: true) == .offline
                    && GitHubAPIError.timedOut(host: "github.com").workItemError(isDefaultHost: true) == .timedOut
                    && GitHubAPIError.tokenRejected(host: "github.com").workItemError(isDefaultHost: true) == .signedOut(.github)
                    && GitHubAPIError.cliMissing.workItemError(isDefaultHost: true) == .failed(GitHubAPIError.cliMissing.errorDescription ?? "")
                    && GitHubAPIError.notSignedIn(host: "ghe.example.com").workItemError(isDefaultHost: false) != .signedOut(.github), "Work items keep their existing error cases")
        print("PASS GitHub error messages")
    }

    private static func redirects() throws {
        let require = CoreTests.require
        let origin = URL(string: "https://api.github.com/graphql")
        func target(_ url: String) -> URLRequest? { GitHubAPI.redirect(URLRequest(url: URL(string: url)!), from: origin) }
        try require(target("https://api.github.com/repositories/1/actions") != nil, "A redirect on the same host is followed")
        try require(target("https://evil.example.com/steal") == nil && target("https://api.github.com.evil.example.com/x") == nil
                    && target("http://api.github.com/graphql") == nil, "A redirect to another host or to HTTP is refused")
        try require(GitHubAPI.redirect(URLRequest(url: URL(string: "https://api.github.com/x")!), from: nil) == nil, "A redirect with no known origin is refused")
        print("PASS GitHub redirects stay on the same host")
    }

    private static func mapping(root: URL) async throws {
        let require = CoreTests.require
        let payload = try JSONDecoder().decode(GitHubRepositoryPayload.self, from: try fixture("repository-pull-request.json"))
        let pr = payload.changeRequest
        try require(payload.repository == RemoteRepository(nameWithOwner: "lebojo/Heka", url: "https://github.com/lebojo/Heka",
                                                           description: "Native macOS app to organize projects, Git worktrees and coding agents in real terminals (SwiftUI + SwiftTerm)"),
                    "Map the repository")
        try require(pr?.number == 44 && pr?.state == "MERGED" && pr?.headRefOid == "2c3594eb7e37ff9ae29d4379d59b49517d4a0300" && pr?.baseRefName == "main" && pr?.reviewDecision == nil
                    && pr?.statusCheckRollup?.map(\.title) == ["Build", "Release build"] && pr?.statusCheckRollup?.map(\.workflowName) == ["CI", "CI"]
                    && pr?.statusCheckRollup?.first?.result == "SUCCESS" && pr?.statusCheckRollup?.first?.duration == .seconds(1_240)
                    && pr?.statusCheckRollup?.first?.url == "https://github.com/lebojo/Heka/actions/runs/45716009008/job/139562105184", "Map the pull request and its checks like gh did")
        let mixed = """
        {"data":{"repository":{"nameWithOwner":"a/b","url":"https://github.com/a/b","description":null,"pullRequests":{"nodes":[
        {"number":3,"title":"Fork","url":"u3","state":"OPEN","isDraft":false,"headRefName":"f","headRefOid":"1","baseRefName":"main","reviewDecision":null,"isCrossRepository":true,"commits":{"nodes":[]}},
        {"number":2,"title":"Closed","url":"u2","state":"CLOSED","isDraft":false,"headRefName":"f","headRefOid":"2","baseRefName":"main","reviewDecision":null,"isCrossRepository":false,"commits":{"nodes":[]}},
        {"number":1,"title":"Open","url":"u1","state":"OPEN","isDraft":true,"headRefName":"f","headRefOid":"3","baseRefName":"main","reviewDecision":"APPROVED","isCrossRepository":false,
         "commits":{"nodes":[{"commit":{"statusCheckRollup":{"contexts":{"nodes":[{"__typename":"StatusContext","context":"ci/legacy","state":"PENDING","targetUrl":"https://ci.example.com/1"},null,
         {"__typename":"CheckRun","name":"Lint","status":"IN_PROGRESS","conclusion":null,"detailsUrl":"d","startedAt":"2026-11-30T10:00:00Z","completedAt":null,"checkSuite":null}]}}}}]}}]}}}}
        """
        let chosen = try JSONDecoder().decode(GitHubRepositoryPayload.self, from: Data(mixed.utf8)).changeRequest
        try require(chosen?.number == 1 && chosen?.isDraft == true && chosen?.reviewDecision == "APPROVED" && chosen?.statusCheckRollup?.map(\.result) == ["PENDING", "IN_PROGRESS"]
                    && chosen?.statusCheckRollup?.first?.title == "ci/legacy" && chosen?.statusCheckRollup?.first?.url == "https://ci.example.com/1",
                    "Prefer the open pull request of the same repository; read legacy statuses and running checks")
        let none = try JSONDecoder().decode(GitHubRepositoryPayload.self, from: Data(#"{"data":{"repository":{"nameWithOwner":"a/b","url":"u","description":null}}}"#.utf8))
        try require(none.changeRequest == nil && none.repository?.nameWithOwner == "a/b", "No pull request is a valid empty answer")
        let missing = try JSONDecoder().decode(GitHubRepositoryPayload.self, from: Data(#"{"data":{"repository":null}}"#.utf8))
        try require(missing.repository == nil, "A missing repository decodes as nil")
        let runs = try GitHubWorkflowRuns.runs(from: try fixture("workflow-runs.json"))
        try require(runs.count == 1 && runs[0].databaseId == 45716009008 && runs[0].displayTitle == "Resolve all open issues (#28–#43)" && runs[0].workflowName == "CI"
                    && runs[0].status == "completed" && runs[0].conclusion == "success" && runs[0].headSha == "2c3594eb7e37ff9ae29d4379d59b49517d4a0300"
                    && runs[0].url == "https://github.com/lebojo/Heka/actions/runs/45716009008" && runs[0].duration == .seconds(1_244), "Map workflow runs like gh run list did")
        let running = try GitHubWorkflowRuns.runs(from: Data(#"{"workflow_runs":[{"id":1,"display_title":null,"name":null,"status":"in_progress","conclusion":null,"head_sha":"a","html_url":"u","run_started_at":null,"updated_at":null}]}"#.utf8))
        try require(running.first?.result == "in_progress" && running.first?.duration == nil, "A running workflow has no conclusion yet")
        let page = try WorkItemHTTP.decode(GitHubWorkItems.self, from: try fixture("work-items.json")).page(repository: "lebojo/Heka")
        try require(page.items.count >= 3 && page.items.allSatisfy { $0.source == .github } && page.isTruncated, "Decode a real work items answer")
        print("PASS GitHub response mapping on captured replies")
    }

    private static func sshAliases(root: URL) async throws {
        let require = CoreTests.require
        let ssh = root.appendingPathComponent("fake-ssh")
        let script = #"""
        #!/usr/bin/python3
        import sys,json,pathlib
        args=sys.argv[1:]
        with open(pathlib.Path(__file__).with_suffix('.calls'),'a') as f: f.write(json.dumps(args)+'\n')
        alias=args[1]
        if alias == 'work-alias': print('user git\nhostname GHE.Example.com\nport 22')
        elif alias == 'tunnel-alias': print('hostname ssh.github.com\nport 443')
        elif alias == 'broken-alias': print('ssh: boom',file=sys.stderr);sys.exit(255)
        elif alias == 'odd-alias': print('hostname evil.com/path')
        elif alias == 'empty-alias': pass
        else: print('hostname ' + alias)
        """#
        try script.write(to: ssh, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: ssh.path)
        let callsURL = ssh.appendingPathExtension("calls")
        func resolve(_ remote: String) async -> String? {
            guard let address = RemoteWebAddress(remoteURL: remote) else { return nil }
            return await GitHubAPI.host(of: address, remoteURL: remote, at: root.path, ssh: ssh)
        }
        try require(GitHubAPI.isSSH("git@github.com:o/r.git") && GitHubAPI.isSSH("ssh://git@host:2222/o/r.git") && GitHubAPI.isSSH("git+ssh://host/o/r")
                    && !GitHubAPI.isSSH("https://github.com/o/r") && !GitHubAPI.isSSH("git://github.com/o/r.git"), "Only SSH remotes can name an alias")
        try require(GitHubAPI.hostname(inSSHConfiguration: Data("user git\nhostname GHE.Example.com\nport 22\n".utf8)) == "ghe.example.com"
                    && GitHubAPI.hostname(inSSHConfiguration: Data("user git\n".utf8)) == nil
                    && GitHubAPI.hostname(inSSHConfiguration: Data("hostname bad host\n".utf8)) == nil, "Read the hostname line of ssh -G")
        let real = await resolve("git@work-alias:o/r.git")
        let again = await resolve("ssh://git@work-alias/o/r.git")
        try require(real == "GHE.Example.com".lowercased() && again == real && calls(callsURL) == [["-G", "work-alias"]], "An SSH alias is resolved with ssh -G, once")
        let https = await resolve("https://other-alias.example.com/o/r.git")
        try require(https == "other-alias.example.com" && calls(callsURL).count == 1, "An HTTPS remote needs no lookup")
        let tunnel = await resolve("git@tunnel-alias:o/r.git")
        let direct = await resolve("git@github.com:o/r.git")
        try require(tunnel == "github.com" && direct == "github.com", "The SSH-over-443 host is github.com")
        let broken = await resolve("git@broken-alias:o/r.git")
        let empty = await resolve("git@empty-alias:o/r.git")
        let odd = await resolve("git@odd-alias:o/r.git")
        try require(broken == "broken-alias" && empty == "empty-alias" && odd == "odd-alias", "When ssh fails or gives nothing usable the name is kept")
        _ = await resolve("git@broken-alias:o/r.git")
        try require(calls(callsURL).filter { $0 == ["-G", "broken-alias"] }.count == 1, "A failed lookup is not repeated on every poll")
        let missing = await GitHubAPI.host(of: RemoteWebAddress(remoteURL: "git@x-alias:o/r.git")!, remoteURL: "git@x-alias:o/r.git", at: root.path, ssh: URL(fileURLWithPath: "/nonexistent/ssh"))
        try require(missing == "x-alias", "A missing ssh keeps the name")
        print("PASS SSH host aliases")
    }

    private static func forks(root: URL) async throws {
        let require = CoreTests.require
        let fork = try JSONDecoder().decode(GitHubRepositoryPayload.self, from: try fixture("repository-fork-pull-request.json"))
        try require(fork.repository?.nameWithOwner == "cli/cli" && fork.changeRequest?.number == 15380 && fork.changeRequest?.headRefName == "fix/pr-close-delete-branch-closed"
                    && fork.changeRequest?.statusCheckRollup?.count == 2, "A pull request opened from the fork against its parent is found, with the parent as repository")
        func payload(own: String, parent: String) throws -> GitHubRepositoryPayload {
            func node(_ number: Int, _ state: String, cross: Bool, owner: String) -> String {
                #"{"number":\#(number),"title":"t","url":"u\#(number)","state":"\#(state)","isDraft":false,"headRefName":"f","headRefOid":"o","baseRefName":"main","reviewDecision":null,"isCrossRepository":\#(cross),"headRepositoryOwner":{"login":"\#(owner)"},"commits":{"nodes":[]}}"#
            }
            let ownNodes = own.isEmpty ? "" : node(1, own, cross: false, owner: "me")
            let parentNodes = [parent.isEmpty ? nil : node(2, parent, cross: true, owner: "ME"), node(3, "OPEN", cross: true, owner: "someone-else")].compactMap { $0 }.joined(separator: ",")
            return try JSONDecoder().decode(GitHubRepositoryPayload.self, from: Data(#"{"data":{"repository":{"nameWithOwner":"me/app","url":"https://github.com/me/app","description":null,"owner":{"login":"me"},"pullRequests":{"nodes":[\#(ownNodes)]},"parent":{"nameWithOwner":"org/app","url":"https://github.com/org/app","description":null,"pullRequests":{"nodes":[\#(parentNodes)]}}}}}"#.utf8))
        }
        let inFork = try payload(own: "CLOSED", parent: "OPEN")
        try require(inFork.changeRequest?.number == 1 && inFork.repository?.nameWithOwner == "me/app", "A pull request inside the fork still wins")
        let inParent = try payload(own: "", parent: "MERGED")
        try require(inParent.changeRequest?.number == 2 && inParent.repository?.nameWithOwner == "org/app", "Only pull requests from the fork's owner count, whatever the case of the name")
        let none = try JSONDecoder().decode(GitHubRepositoryPayload.self, from: Data(#"{"data":{"repository":{"nameWithOwner":"me/app","url":"u","description":null,"owner":{"login":"me"},"pullRequests":{"nodes":[]},"parent":{"nameWithOwner":"org/app","url":"u2","description":null,"pullRequests":{"nodes":[{"number":9,"title":"t","url":"u","state":"OPEN","isDraft":false,"headRefName":"f","headRefOid":"o","baseRefName":"main","reviewDecision":null,"isCrossRepository":true,"headRepositoryOwner":{"login":"other"},"commits":{"nodes":[]}}]}}}}}"#.utf8))
        try require(none.changeRequest == nil && none.repository?.nameWithOwner == "me/app", "A parent pull request from someone else's fork is ignored")

        let repository = root.appendingPathComponent("fork-repo")
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-b", "feature"], at: repository.path)
        _ = try await GitService.run(["remote", "add", "origin", "git@github.com:joshbarros/gh-cli.git"], at: repository.path)
        let (gh, _) = try fakeGH(in: root, name: "fake-gh-fork")
        let github = FakeGitHub { request, _ in
            let path = request.url?.path ?? ""
            if path == "/graphql", request.query.contains("withPullRequest") { return .init(body: String(decoding: (try? fixture("repository-fork-pull-request.json")) ?? Data(), as: UTF8.self)) }
            if path == "/graphql" { return .init(body: String(decoding: (try? fixture("review-threads-empty.json")) ?? Data(), as: UTF8.self)) }
            return .init(body: #"{"workflow_runs":[]}"#)
        }
        let snapshot = try await InspectorService.github(at: repository.path, branch: GitBranch(name: "fix/pr-close-delete-branch-closed", isDetached: false), headSHA: "sha",
                                                         api: makeAPI(github, gh: gh))
        let requests = github.requests
        let threads = requests.first { $0.query.contains("reviewThreads") }
        let runs = requests.first { $0.url?.path.hasSuffix("/actions/runs") == true }
        try require(snapshot.repository.nameWithOwner == "cli/cli" && snapshot.changeRequest?.number == 15380 && requests.count == 3
                    && requests.first?.variables["owner"] as? String == "joshbarros" && threads?.variables["owner"] as? String == "cli" && threads?.variables["name"] as? String == "cli"
                    && runs?.url?.path == "/repos/cli/cli/actions/runs", "Checks, runs and review threads follow the parent that owns the pull request, in the same three requests")
        let sso = FakeGitHub { request, _ in
            let path = request.url?.path ?? ""
            if path == "/graphql" {
                return .init(body: #"{"data":{"repository":{"nameWithOwner":"joshbarros/gh-cli","url":"https://github.com/joshbarros/gh-cli","description":null,"owner":{"login":"joshbarros"},"pullRequests":{"nodes":[]},"parent":{"nameWithOwner":"cli/cli","url":"https://github.com/cli/cli","description":null,"pullRequests":null}}},"errors":[{"type":"FORBIDDEN","path":["repository","parent","pullRequests"],"message":"Resource protected by organization SAML enforcement."}]}"#)
            }
            return .init(body: #"{"workflow_runs":[]}"#)
        }
        let partial = try await InspectorService.github(at: repository.path, branch: GitBranch(name: "feature", isDetached: false), headSHA: "sha", api: makeAPI(sso, gh: gh))
        try require(partial.repository.nameWithOwner == "joshbarros/gh-cli" && partial.changeRequest == nil && partial.changeRequestError?.contains("single sign-on") == true,
                    "An error on the parent's pull requests keeps the fork's panel and shows the error as the pull request's")
        let reply: [String: Any] = ["data": ["repository": [:]]]
        try require(!GitHubAPI.isPartial(reply, errors: [["path": ["repository"]]], root: "repository")
                    && !GitHubAPI.isPartial(["data": ["repository": NSNull()]], errors: [["path": ["repository", "parent"]]], root: "repository")
                    && !GitHubAPI.isPartial(reply, errors: [["message": "x"]], root: "repository")
                    && GitHubAPI.isPartial(reply, errors: [["path": ["repository", "parent", "pullRequests"]]], root: "repository"),
                    "Only errors under a repository that came back are partial")
        print("PASS fork pull requests against the parent repository")
    }
}

import Foundation

enum ReviewService {
    private static let gitlabPageSize = 100
    private static let pageLimit = 10
    private static let failedJobLimit = 5

    @concurrent static func githubThreads(number: Int, repository: RemoteRepository, at path: String, executable gh: URL) async throws -> [ReviewThread] {
        let parts = repository.nameWithOwner.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return [] }
        let arguments = ["api", "graphql"] + hostname(of: repository) + ["-f", "query=" + GitHubReviewThreads.query, "-f", "owner=" + parts[0],
                                                                       "-f", "name=" + parts[1], "-F", "number=\(number)"]
        var threads: [ReviewThread] = []
        var cursor: String?
        for _ in 1...pageLimit {
            let data = try await GitInvoker.read(gh, arguments + (cursor.map { ["-f", "cursor=" + $0] } ?? []), at: path)
            let page = try JSONDecoder().decode(GitHubReviewThreads.self, from: data)
            threads += page.threads
            guard let next = page.nextCursor else { break }
            cursor = next
        }
        return ReviewThread.ordered(threads)
    }

    @concurrent static func gitlabThreads(of request: ChangeRequest, at path: String, executable glab: URL) async throws -> [ReviewThread] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var discussions: [GitLabDiscussion] = []
        for page in 1...pageLimit {
            let endpoint = "projects/:id/merge_requests/\(request.number)/discussions?per_page=\(gitlabPageSize)&page=\(page)"
            let batch = try decoder.decode([GitLabDiscussion].self, from: try await GitInvoker.read(glab, ["api", endpoint], at: path))
            discussions += batch
            if batch.count < gitlabPageSize { break }
        }
        return ReviewThread.ordered(discussions.compactMap { $0.reviewThread(of: request) })
    }

    @concurrent static func reply(_ body: String, to thread: ReviewThread, in remote: RemoteSnapshot, at path: String,
                                  executable override: URL? = nil) async throws {
        guard let request = remote.changeRequest else { throw ReadCommandError(message: String(localized: remote.hosting.noChangeRequestMessage)) }
        guard let cli = GitInvoker.executable(named: remote.hosting.cli, at: path, override: override) else {
            throw ReadCommandError(message: String(localized: remote.hosting.missingCLIMessage))
        }
        let arguments = switch remote.hosting {
        case .github:
            ["api", "graphql"] + hostname(of: remote.repository)
                + ["-f", "query=" + GitHubReviewThreads.replyMutation, "-f", "thread=" + thread.id, "-f", "body=" + body]
        case .gitlab:
            ["api", "-X", "POST", "projects/:id/merge_requests/\(request.number)/discussions/\(thread.id.percentEncodedQueryValue)/notes",
             "-f", "body=" + body]
        }
        _ = try await GitInvoker.run(cli, arguments, at: path, timeout: 30, limit: 1_048_576, readOnly: false)
    }

    @concurrent static func failingLog(of check: FailedCheck, in repository: RemoteRepository, at path: String,
                                       executable override: URL? = nil) async throws -> String {
        if let reason = check.logUnavailableReason { throw ReadCommandError(message: reason) }
        guard let cli = GitInvoker.executable(named: check.hosting.cli, at: path, override: override) else {
            throw ReadCommandError(message: String(localized: check.hosting.missingCLIMessage))
        }
        func read(_ arguments: [String]) async throws -> String {
            do {
                let output = try await GitInvoker.readOutput(cli, arguments, at: path, timeout: 60, limit: CheckLog.fetchLimit, overflow: .tail)
                return String(decoding: output.data, as: UTF8.self)
            } catch is CancellationError { throw CancellationError() }
            catch let error as ReadCommandError where error.status != nil {
                throw ReadCommandError(message: CheckLog.failure(error.message, hosting: check.hosting), status: error.status)
            }
        }
        let log: String
        switch check.log {
        case .githubRun(let id, let job):
            log = try await read(["run", "view", id] + (job.map { ["--job", $0] } ?? []) + ["--log-failed", "--repo", repository.url])
        case .gitlabJob(let project, let id):
            log = try await read(["api", "projects/\(project.percentEncodedQueryValue)/jobs/\(id)/trace"])
        case .gitlabPipeline(let project, let id):
            let endpoint = "projects/\(project.percentEncodedQueryValue)/pipelines/\(id)/jobs?scope[]=failed&per_page=\(failedJobLimit)"
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let jobs = try decoder.decode([GitLabJob].self, from: Data(try await read(["api", endpoint]).utf8))
            var traces: [String] = []
            for job in jobs.prefix(failedJobLimit) {
                guard let id = job.id else { continue }
                traces.append("=== \(job.name) ===\n" + (try await read(["api", "projects/\(project.percentEncodedQueryValue)/jobs/\(id)/trace"])))
            }
            log = traces.joined(separator: "\n\n")
        case .external:
            log = ""
        }
        guard !log.allSatisfy(\.isWhitespace) else {
            throw ReadCommandError(message: String(localized: "\(check.hosting.title) returned an empty log for this check: no failed step produced output."))
        }
        return log
    }

    @concurrent static func draft(_ prompt: String, agent: ConversationAgent, accountDirectory: String? = nil, at path: String) async throws -> String {
        let marker = "HEKA-\(UUID().uuidString)"
        let searchPath = await LoginShell.loadSearchPath()
        let shell = LoginShell.running("printf '%s' \"$1\"; shift; exec \"$@\"", arguments: ["heka", marker] + agent.command(agent.draftCommand(prompt), inAccount: accountDirectory),
                                       searchPath: searchPath)
        let data = try await CommandRunner.run(URL(fileURLWithPath: shell.executable), shell.arguments, at: path,
                                               timeout: 300, limit: 262_144, readOnly: false)
        let reply = LoginShell.value(after: marker, in: String(decoding: data, as: UTF8.self)) ?? ""
        guard !reply.isEmpty else { throw ReadCommandError(message: String(localized: "The agent returned an empty reply.")) }
        return reply
    }

    private static func hostname(of repository: RemoteRepository) -> [String] {
        guard let host = URL(string: repository.url)?.host(), host.lowercased() != "github.com" else { return [] }
        return ["--hostname", host]
    }
}

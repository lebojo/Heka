import Foundation

enum InspectorService {
    @concurrent static func children(at url: URL) async throws -> [ExplorerEntry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        return try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys))
            .filter { $0.lastPathComponent != ".git" && $0.lastPathComponent != ".DS_Store" }
            .map { url in
                let values = try url.resourceValues(forKeys: keys)
                return ExplorerEntry(url: url, isDirectory: values.isDirectory == true && values.isPackage != true && values.isSymbolicLink != true,
                                     isSymbolicLink: values.isSymbolicLink == true)
            }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    static func textFile(_ url: URL) async throws -> String {
        try await textContent(url).previewText
    }

    static let previewLimit = 131_072
    static let editableLimit = 4_194_304

    @concurrent static func writeTextFile(_ text: String, to url: URL, replacing expected: String?) async throws {
        let target = url.resolvingSymlinksInPath()
        guard try target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ReadCommandError(message: String(localized: "This file can’t be saved. Use the Finder to open it."))
        }
        if let expected {
            let current = try await textContent(target, limit: editableLimit)
            guard !current.isTruncated, current.text == expected else { throw TextFileWriteError.changedOnDisk }
        }
        let handle = try FileHandle(forUpdating: target)
        defer { try? handle.close() }
        let original = try handle.readToEnd() ?? Data()
        let keepsByteOrderMark = original.startsWithUTF8ByteOrderMark
        let output = (keepsByteOrderMark ? Data.utf8ByteOrderMark : Data()) + Data(text.utf8)
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: output)
            try handle.truncate(atOffset: UInt64(output.count))
        } catch {
            try? handle.seek(toOffset: 0)
            try? handle.write(contentsOf: original)
            try? handle.truncate(atOffset: UInt64(original.count))
            throw error
        }
    }

    @concurrent static func textContent(_ url: URL, limit: Int = previewLimit) async throws -> TextContent {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else { throw ReadCommandError(message: String(localized: "This file can’t be previewed. Use the Finder to open it.")) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        var prefix = Data(data.prefix(limit))
        if data.count > limit {
            var start = prefix.count - 1
            while start > 0 && prefix[start] & 0xC0 == 0x80 { start -= 1 }
            let lead = prefix[start]
            let width = lead >= 0xF0 && lead <= 0xF4 ? 4 : (lead >= 0xE0 && lead <= 0xEF ? 3 : (lead >= 0xC2 && lead <= 0xDF ? 2 : 1))
            if prefix.count - start < width { prefix.removeSubrange(start...) }
        }
        guard !data.contains(0), let text = String(data: prefix, encoding: .utf8) else {
            throw ReadCommandError(message: String(localized: "This file isn’t UTF-8 text. Open it in its app."))
        }
        return TextContent(text: text, isTruncated: data.count > limit)
    }

    @concurrent static func localGit(at path: String, changesIn paths: [String]? = nil) async throws -> LocalGitSnapshot {
        let location = try await GitRootCache.shared.location(at: path)
        let root = location.root, repository = location.repository
        let configuration = try await GitFilterGuard.shared.configuration(at: root)
        let status = try await status(at: root, paths: paths, configuration: configuration)
        let branch = repository?.branch
        let remotes = configuration.remotes
        let publishedBranch = branch.flatMap { $0.isDetached ? nil : $0.name }
        var tracking = status.tracking
        if let publishedBranch, tracking != nil {
            tracking?.tracksSameBranch = remotes.tracksSameBranch(publishedBranch)
            let tracksOtherBranch = tracking?.upstream != nil && tracking?.tracksSameBranch == false
            if tracksOtherBranch || tracking?.goneUpstream != nil, let upstream = remotes.upstream(of: publishedBranch),
               let repository, !GitBranchProtection.isDefaultBranch(upstream.branch, of: upstream.remote, in: repository.commonDirectory) {
                tracking?.namedUpstream = upstream
            }
            if tracking?.isPublished == false { tracking?.remote = remotes.pushRemote(for: publishedBranch) }
            if tracking?.goneUpstream != nil, paths == nil, let repository, let headSHA = status.headSHA {
                tracking?.mergeState = await BranchMergeCache.shared.state(of: publishedBranch, headSHA: headSHA, in: repository, at: root,
                                                                     remoteNames: remotes.names)
            }
        }
        let pushRemote = tracking?.namedUpstream?.remote ?? publishedBranch.flatMap(remotes.pushRemote(for:))
        let shown = Array(status.changes.prefix(LocalGitSnapshot.changeLimit))
        return LocalGitSnapshot(root: root, branch: branch, headSHA: status.headSHA, changes: shown,
                                omittedChanges: status.changes.count - shown.count + (status.isTruncated ? 1 : 0),
                                isTruncated: status.isTruncated ? true : nil,
                                containsStagedChanges: status.isTruncated || status.changes.contains(where: \.isStaged), tracking: tracking,
                                remoteWebAddresses: remotes.webAddresses, primaryRemote: remotes.primaryName, pushRemote: pushRemote)
    }

    @concurrent private static func status(at root: String, paths: [String]?, configuration: GitFilterGuard.Configuration) async throws -> GitStatus {
        guard paths?.isEmpty != true else {
            let head = try? await GitInvoker.read(["rev-parse", "--verify", "HEAD"], at: root)
            return GitStatus(headSHA: head.map(trimmed))
        }
        let output = try await GitInvoker.readOutput(GitStatus.arguments(limitedTo: paths), at: root, limit: GitStatus.outputLimit, overflow: .truncate,
                                                  gitConfiguration: configuration.overrides)
        return GitStatus.parse(output.data, isTruncated: output.isTruncated)
    }

    @concurrent static func perform(_ action: GitAction, at root: String) async throws {
        _ = try await GitInvoker.run(action.arguments, at: root, timeout: action.timeout,
                                        limit: 0, readOnly: false, overflow: .discard)
    }

    @concurrent static func diff(_ change: GitChange, at root: String,
                                 including kinds: Set<GitDiffSection.Kind> = [.staged, .unstaged]) async throws -> GitDiff {
        if change.isUntracked {
            let url = URL(fileURLWithPath: root).appendingPathComponent(change.path)
            let content = try await textContent(url)
            let isExecutable = FileManager.default.isExecutableFile(atPath: url.path)
            return GitDiff(path: change.path, sections: [.untracked(path: change.path, content: content, isExecutable: isExecutable)])
        }
        let safety = try await GitFilterGuard.shared.configuration(at: root).overrides
        async let staged = kinds.contains(.staged) ? section(diffFlags + ["--cached", "--"] + change.paths, at: root, kind: .staged, safety: safety) : nil
        async let unstaged = kinds.contains(.unstaged) ? section(diffFlags + ["--"] + change.paths, at: root, kind: .unstaged, safety: safety) : nil
        return GitDiff(path: change.path, sections: try await [staged, unstaged].compactMap { $0 })
    }

    static func root(at path: String) async throws -> String {
        try await GitRootCache.shared.root(at: path)
    }

    @concurrent static func branches(at root: String, limit: Int = 200) async throws -> GitBranchList {
        let refs = String(decoding: try await GitInvoker.read(["for-each-ref", "--sort=-committerdate", "--format=%(refname)%09%(symref)",
                                                                    "refs/heads", "refs/remotes"], at: root), as: UTF8.self)
        let branch = GitRepository.containing(root)?.branch
        let current = branch.flatMap { $0.isDetached ? nil : "refs/heads/" + $0.name }
        let all = refs.split(separator: "\n").compactMap { line -> ComparisonBranch? in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count == 2, fields[1].isEmpty, String(fields[0]) != current else { return nil }
            return ComparisonBranch(reference: String(fields[0]))
        }
        let candidates = DefaultBranch.references(remoteHeads: DefaultBranch.remoteHeads(in: refs))
        let preferred = candidates.lazy.compactMap { candidate in all.first { $0.reference == candidate } }.first
        var shown = Array(all.prefix(limit))
        if let preferred, !shown.contains(preferred) { shown.insert(preferred, at: 0) }
        return GitBranchList(branches: shown, defaultBranch: preferred, omitted: all.count - shown.count)
    }

    @concurrent static func comparison(with base: ComparisonBranch, at root: String) async throws -> BranchComparison {
        try validate(base)
        async let changes = comparedChanges(with: base, at: root)
        async let commits = GitInvoker.read(["rev-list", "--count", base.reference + "..HEAD", "--"], at: root)
        let all = try await changes
        let shown = Array(all.prefix(LocalGitSnapshot.changeLimit))
        return BranchComparison(base: base, commits: Int(trimmed(try await commits)) ?? 0, changes: shown, omittedChanges: all.count - shown.count)
    }

    @concurrent static func comparedChanges(with base: ComparisonBranch, at root: String, paths: [String]? = nil) async throws -> [GitChange] {
        try validate(base)
        let safety = try await GitFilterGuard.shared.configuration(at: root).overrides
        let arguments = diffFlags + ["--name-status", "-z", "--find-renames", base.reference + "...HEAD", "--"] + (paths ?? [])
        return GitChange.parseNameStatus(try await GitInvoker.read(arguments, at: root, gitConfiguration: safety))
    }

    @concurrent static func comparedChange(_ change: GitChange, with base: ComparisonBranch, at root: String) async throws -> GitChange? {
        let listed = try await comparedChanges(with: base, at: root, paths: change.paths)
        guard let found = GitChange.matching(change.path, in: listed) else { return nil }
        guard found.mayHideRename else { return found }
        return GitChange.matching(change.path, in: try await comparedChanges(with: base, at: root)) ?? found
    }

    @concurrent static func comparisonDiff(_ change: GitChange, base: ComparisonBranch, at root: String) async throws -> GitDiff {
        let resolved = change.originalPath == nil ? try await comparedChange(change, with: base, at: root) ?? change : change
        return try await comparisonDiff(resolved: resolved, base: base, at: root)
    }

    @concurrent static func comparisonDiff(resolved change: GitChange, base: ComparisonBranch, at root: String) async throws -> GitDiff {
        try validate(base)
        let arguments = diffFlags + ["--find-renames", base.reference + "...HEAD", "--"] + change.paths
        let safety = try await GitFilterGuard.shared.configuration(at: root).overrides
        let section = try await section(arguments, at: root, kind: .committed, safety: safety)
        return GitDiff(path: change.path, sections: [section].compactMap { $0 })
    }

    private static let diffFlags = ["--literal-pathspecs", "--no-pager", "diff", "--no-ext-diff", "--no-textconv", "--no-color", "--ignore-submodules=dirty", "--submodule=short"]

    private static func validate(_ base: ComparisonBranch) throws {
        guard base.isBranchReference else { throw ReadCommandError(message: String(localized: "Choose a branch to compare with.")) }
    }

    private static func trimmed(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
    }

    @concurrent private static func section(_ arguments: [String], at root: String, kind: GitDiffSection.Kind,
                                            safety: [String: String]) async throws -> GitDiffSection? {
        let patch = String(decoding: try await GitInvoker.read(arguments, at: root, limit: 524_288, gitConfiguration: safety), as: UTF8.self)
        return patch.isEmpty ? nil : GitDiffSection(kind: kind, patch: patch)
    }

    @concurrent static func remote(for local: LocalGitSnapshot) async throws -> RemoteSnapshot {
        switch await hosting(at: local.root) {
        case .github: try await github(at: local.root, branch: local.branch, headSHA: local.headSHA)
        case .gitlab: try await gitlab(at: local.root, branch: local.branch, headSHA: local.headSHA)
        }
    }

    @concurrent static func hosting(at root: String) async -> GitHosting {
        let configuration = try? await GitFilterGuard.shared.configuration(at: root)
        return configuration?.remotes.primaryURL.map(GitHosting.init(remoteURL:)) ?? .github
    }

    @concurrent static func gitlab(at path: String, branch: GitBranch?, headSHA: String?, executable override: URL? = nil) async throws -> RemoteSnapshot {
        guard let glab = GitInvoker.executable(named: "glab", at: path, override: override) else {
            throw ReadCommandError(message: String(localized: GitHosting.gitlab.missingCLIMessage))
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        func api<Value: Decodable>(_ endpoint: String, as type: Value.Type) async throws -> Value {
            try decoder.decode(Value.self, from: try await GitInvoker.read(glab, ["api", endpoint], at: path))
        }
        let repository = try await api("projects/:id", as: GitLabProject.self).repository
        var changeRequest: ChangeRequest?
        var changeRequestError: String?
        if let branch, !branch.isDetached {
            do {
                let requests = try await api("projects/:id/merge_requests?source_branch=\(branch.name.percentEncodedQueryValue)&order_by=updated_at&per_page=20",
                                             as: [GitLabMergeRequest].self)
                if let summary = requests.first(where: \.isOpen) ?? requests.first {
                    let request = try await api("projects/:id/merge_requests/\(summary.iid)", as: GitLabMergeRequest.self)
                    var jobs: [GitLabJob]?
                    if let pipeline = request.headPipeline {
                        jobs = try? await api(pipeline.jobsEndpoint, as: [GitLabJob].self)
                    }
                    changeRequest = request.changeRequest(checks: jobs?.map(\.check))
                }
            } catch is CancellationError { throw CancellationError() }
            catch { changeRequestError = error.localizedDescription }
        }
        var runs: [PipelineRun] = []
        var checksError: String?
        if let headSHA {
            do {
                runs = try await api("projects/:id/pipelines?sha=\(headSHA.percentEncodedQueryValue)&per_page=10", as: [GitLabPipeline].self).map(\.run)
            } catch is CancellationError { throw CancellationError() }
            catch { checksError = error.localizedDescription }
        }
        var reviewThreads: [ReviewThread]?
        var reviewsError: String?
        if let changeRequest {
            do {
                reviewThreads = try await ReviewService.gitlabThreads(of: changeRequest, at: path, executable: glab)
                    .map { $0.anchored(at: changeRequest.headRefOid, localHead: headSHA) }
            }
            catch is CancellationError { throw CancellationError() }
            catch { reviewsError = error.localizedDescription }
        }
        return RemoteSnapshot(hosting: .gitlab, repository: repository, changeRequest: changeRequest, runs: runs,
                              changeRequestError: changeRequestError, checksError: checksError, reviewThreads: reviewThreads, reviewsError: reviewsError)
    }

    @concurrent static func github(at path: String, branch: GitBranch?, headSHA: String?, api: GitHubAPI = .shared) async throws -> RemoteSnapshot {
        let address = try await GitHubAPI.repository(at: path)
        let branchName = branch.flatMap { $0.isDetached ? nil : $0.name }
        let (data, partialError) = try await api.graphQL(GitHubRepositoryPayload.query, variables: [
            "owner": .string(address.owner), "name": .string(address.name), "branch": .string(branchName ?? ""), "withPullRequest": .bool(branchName != nil),
        ], host: address.host, at: path, keeping: "repository")
        let payload = try JSONDecoder().decode(GitHubRepositoryPayload.self, from: data)
        guard let repository = payload.repository else { throw GitHubAPIError.notFound(host: address.host) }
        let pr = payload.changeRequest
        let parts = repository.nameWithOwner.split(separator: "/", maxSplits: 1).map(String.init)
        let owning = parts.count == 2 ? GitHubAPI.Repository(host: address.host, owner: parts[0], name: parts[1]) : address
        async let loadedRuns = githubRuns(of: owning, commit: headSHA, at: path, api: api)
        async let loadedThreads = githubThreads(of: pr, in: repository, localHead: headSHA, at: path, api: api)
        let (runs, checksError) = try await loadedRuns
        let (reviewThreads, reviewsError) = try await loadedThreads
        return RemoteSnapshot(repository: repository, changeRequest: pr, runs: runs, changeRequestError: pr == nil ? partialError?.localizedDescription : nil,
                              checksError: checksError,
                              reviewThreads: reviewThreads, reviewsError: reviewsError)
    }

    private static func githubRuns(of address: GitHubAPI.Repository, commit: String?, at path: String, api: GitHubAPI) async throws -> ([PipelineRun], String?) {
        guard let commit else { return ([], nil) }
        do {
            let data = try await api.rest("repos/\(address.owner)/\(address.name)/actions/runs",
                                          query: [URLQueryItem(name: "head_sha", value: commit), URLQueryItem(name: "per_page", value: "10")],
                                          host: address.host, at: path)
            return (try GitHubWorkflowRuns.runs(from: data), nil)
        } catch is CancellationError { throw CancellationError() }
        catch { return ([], error.localizedDescription) }
    }

    private static func githubThreads(of pr: ChangeRequest?, in repository: RemoteRepository, localHead: String?, at path: String,
                                      api: GitHubAPI) async throws -> ([ReviewThread]?, String?) {
        guard let pr else { return (nil, nil) }
        do {
            let threads = try await ReviewService.githubThreads(number: pr.number, repository: repository, at: path, api: api)
            return (threads.map { $0.anchored(at: pr.headRefOid, localHead: localHead) }, nil)
        } catch is CancellationError { throw CancellationError() }
        catch { return (nil, error.localizedDescription) }
    }
}

import Foundation

enum GitService {
    @concurrent static func run(_ arguments: [String], at path: String, timeout: TimeInterval = 90,
                                overflow: CommandRunner.OutputOverflow = .stop) async throws -> String {
        try await git(arguments, at: path, timeout: timeout, readOnly: false, overflow: overflow)
    }

    @concurrent static func read(_ arguments: [String], at path: String, timeout: TimeInterval = 20) async throws -> String {
        try await git(arguments, at: path, timeout: timeout, readOnly: true, overflow: .stop)
    }

    private static func git(_ arguments: [String], at path: String, timeout: TimeInterval, readOnly: Bool,
                            overflow: CommandRunner.OutputOverflow) async throws -> String {
        let data = try await GitInvoker.run(arguments, at: path,
                                                timeout: timeout, limit: 4_194_304, readOnly: readOnly, overflow: overflow)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @concurrent static func createWorktree(project: Project, branch: String, remote: String? = nil, root: URL = WorkspaceDisk.worktreesDirectory, timeout: TimeInterval = 90) async throws -> Worktree {
        guard !branch.isEmpty, !branch.hasPrefix("-") else {
            throw WorkspaceError(message: String(localized: "Enter a branch name, for example feature/interface."))
        }
        try await GitInvoker.prepare(at: project.path)
        let root = GitInvoker.worktreesDirectory(forProjectAt: project.path, default: root)
        _ = try await run(["check-ref-format", "--branch", branch], at: project.path, timeout: 10)
        let source = try await branchSource(branch, at: project.path)
        if source == .checkedOut {
            throw WorkspaceError(message: String(localized: "The branch “\(branch)” is already used by another worktree or by the project folder."))
        }
        if source == .new { _ = try await run(["rev-parse", "--verify", "HEAD"], at: project.path, timeout: 10) }
        if let home = GitInvoker.pathMap(near: project.path)?.containerHomeHostPath {
            try? EnvironmentDisk.createGuestFolder(root, in: URL(fileURLWithPath: home, isDirectory: true))
            guard !EnvironmentPathGuard.hasSymbolicLink(in: root.path, below: home) else {
                throw WorktreeCreationError(path: root.path, branch: branch, reason: unreachableFolder.message)
            }
        } else {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let destination = availableDestination(in: root, name: folderName(project: project.name, branch: branch))
        do {
            guard let folder = GitInvoker.containerPath(forHost: destination.path, near: project.path) else { throw unreachableFolder }
            let arguments = switch (source, remote) {
            case (.new, _): ["worktree", "add", "-b", branch, folder, "HEAD"]
            case (.remote, let remote?): ["worktree", "add", "--track", "-b", branch, folder, "\(remote)/\(branch)"]
            default: ["worktree", "add", folder, branch]
            }
            _ = try await run(arguments, at: project.path, timeout: timeout, overflow: .discard)
        } catch {
            let reason = error is CancellationError ? String(localized: "Creation cancelled.") : error.localizedDescription
            throw WorktreeCreationError(path: WorkspacePath.canonical(destination), branch: branch, reason: reason)
        }
        let path = WorkspacePath.canonical(destination)
        guard belongs(path, to: project) else {
            throw WorktreeCreationError(path: path, branch: branch, reason: unreachableFolder.message)
        }
        return Worktree(name: branch, path: path, terminals: [TerminalRecord(name: "Terminal")])
    }

    private static var unreachableFolder: ReadCommandError {
        ReadCommandError(message: String(localized: "This folder isn’t reachable from inside the environment."))
    }

    static func belongs(_ path: String, to project: Project) -> Bool {
        let placement = GitInvoker.routing.placement(ofHostPath: path)
        return project.environment == HekaEnvironment.mainID ? placement == .host : placement == .environment(project.environment)
    }

    @concurrent static func removeWorktree(project: Project, path: String, timeout: TimeInterval = 90) async throws {
        guard WorkspacePath.canonical(URL(fileURLWithPath: path)) != project.path else {
            throw WorkspaceError(message: String(localized: "The project’s main folder can’t be deleted."))
        }
        try await GitInvoker.prepare(at: project.path)
        if FileManager.default.fileExists(atPath: path) {
            guard let folder = GitInvoker.containerPath(forHost: path, near: project.path) else { throw unreachableFolder }
            _ = try await run(["worktree", "remove", "--force", folder], at: project.path, timeout: timeout, overflow: .discard)
        } else {
            _ = try await run(["worktree", "prune"], at: project.path, timeout: 10, overflow: .discard)
        }
    }

    static func worktreeEntries(in porcelain: String, near project: String? = nil) -> [GitWorktreeEntry] {
        var entries: [GitWorktreeEntry] = []
        var isDropped = false
        for field in porcelain.split(separator: "\0") {
            if field.hasPrefix("worktree ") {
                let path = String(field.dropFirst("worktree ".count))
                let hostPath = project.map { GitInvoker.hostPath(forContainer: path, near: $0) } ?? path
                isDropped = hostPath == nil
                if let hostPath { entries.append(GitWorktreeEntry(path: WorkspacePath.canonical(URL(fileURLWithPath: hostPath)))) }
            } else if isDropped {
                continue
            } else if field.hasPrefix("branch refs/heads/"), !entries.isEmpty {
                entries[entries.count - 1].branch = String(field.dropFirst("branch refs/heads/".count))
            } else if field.hasPrefix("prunable"), !entries.isEmpty {
                entries[entries.count - 1].isPrunable = true
            }
        }
        return entries
    }

    @concurrent static func deletion(of branch: String, _ removal: BranchRemoval, mergeCandidates: [String], at path: String) async throws -> BranchDeletion? {
        switch removal {
        case .keep: nil
        case .force: .forced(branch)
        case .merged: .unchanged(branch, tip: try await requireMerged(branch, into: mergeCandidates, at: path))
        }
    }

    @concurrent static func deleteBranch(_ deletion: BranchDeletion, at path: String) async throws {
        if case .unchanged(let name, _) = deletion, await GitBranchProtection.isCheckedOut(name, inRepositoryAt: path) {
            throw WorkspaceError(message: String(localized: "The branch “\(name)” is checked out in another worktree."))
        }
        do {
            _ = try await run(deletion.arguments, at: path, timeout: 20)
        } catch let failure {
            let currentTip: String?
            do { currentTip = try await tip(of: deletion.name, at: path) } catch { throw failure }
            switch (deletion, currentTip) {
            case (_, nil): break
            case (.unchanged(let name, let checkedTip), let currentTip?) where currentTip != checkedTip:
                throw WorkspaceError(message: String(localized: "The branch “\(name)” changed after it was checked."))
            default: throw failure
            }
        }
        if case .unchanged(let name, _) = deletion {
            _ = try? await run(["config", "--remove-section", "branch." + name], at: path, timeout: 10)
        }
    }

    private static func requireMerged(_ branch: String, into candidates: [String], at path: String) async throws -> String {
        let targets = try await mergeTargets(among: candidates, at: path).filter { $0 != "refs/heads/" + branch }
        guard !targets.isEmpty else { throw UnmergedBranchError(branch: branch, hasMainBranch: false) }
        guard let tip = try await mergedTip(of: branch, into: targets, at: path) else { throw UnmergedBranchError(branch: branch, hasMainBranch: true) }
        return tip
    }

    static func mergeTargets(among candidates: [String], at path: String) async throws -> [String] {
        let output = try await read(["for-each-ref", "--format=%(refname)%09%(upstream)%09%(upstream:track)"] + candidates, at: path, timeout: 10)
        return DefaultBranch.mergeTargets(in: output, candidates: candidates)
    }

    static func isMerged(_ branch: String, into targets: [String], at path: String) async throws -> Bool {
        try await mergedTip(of: branch, into: targets, at: path) != nil
    }

    private static func mergedTip(of branch: String, into targets: [String], at path: String) async throws -> String? {
        let reference = "refs/heads/" + branch
        let merged = try await read(["for-each-ref", "--format=%(refname)%09%(objectname)"] + targets.map { "--merged=" + $0 } + [reference], at: path)
        return listedTip(of: reference, in: merged)
    }

    static func listedTip(of reference: String, in listing: String) -> String? {
        let prefix = reference + "\t"
        return listing.split(whereSeparator: \.isNewline).first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    private static func tip(of branch: String, at path: String) async throws -> String? {
        let reference = "refs/heads/" + branch
        return listedTip(of: reference, in: try await read(["for-each-ref", "--format=%(refname)%09%(objectname)", reference], at: path, timeout: 10))
    }

    static func hasLocalChanges(at path: String) async throws -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        return try await !run(["status", "--porcelain", "--untracked-files=normal"], at: path, timeout: 20).isEmpty
    }

    private enum BranchSource {
        case new, local, remote, checkedOut
    }

    private static func branchSource(_ branch: String, at path: String) async throws -> BranchSource {
        let local = try await read(["branch", "--list", branch], at: path, timeout: 10)
        if let marker = local.first { return marker == "*" || marker == "+" ? .checkedOut : .local }
        let remotes = try await read(["remote"], at: path, timeout: 10).split(whereSeparator: \.isNewline)
        let references = remotes.map { "refs/remotes/\($0)/\(branch)" }
        guard !references.isEmpty else { return .new }
        let found = try await read(["for-each-ref", "--format=%(refname)"] + references, at: path, timeout: 10)
        let existing = Set(found.split(whereSeparator: \.isNewline).map(String.init))
        return references.contains(where: existing.contains) ? .remote : .new
    }

    private static func folderName(project: String, branch: String) -> String {
        let name = "\(project)-\(branch)".replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return String(name.drop { $0 == "." || $0 == "-" })
    }

    private static func availableDestination(in root: URL, name: String) -> URL {
        var destination = root.appendingPathComponent(name, isDirectory: true)
        var suffix = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = root.appendingPathComponent("\(name)-\(suffix)", isDirectory: true)
            suffix += 1
        }
        return destination
    }

    @concurrent static func availableBranches(project: Project) async throws -> [BranchSuggestion] {
        let output = try await read(["for-each-ref", "--sort=-committerdate", "--format=%(refname)\t%(worktreepath)", "refs/heads", "refs/remotes"],
                                    at: project.path, timeout: 10)
        let remotes = try await read(["remote"], at: project.path, timeout: 10).split(whereSeparator: \.isNewline).map(String.init)
        return branchSuggestions(from: output, remotes: remotes)
    }

    @concurrent static func fetchRemotes(project: Project) async throws {
        _ = try await run(["fetch", "--all", "--quiet"], at: project.path, timeout: 30, overflow: .discard)
    }

    static func branchSuggestions(from output: String, remotes: [String]) -> [BranchSuggestion] {
        let localPrefix = "refs/heads/", remotePrefix = "refs/remotes/"
        let remotesByLength = remotes.sorted { $0.count > $1.count }
        let references = output.split(whereSeparator: \.isNewline).map { line in
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            return (name: String(fields[0]), worktree: fields.count > 1 ? String(fields[1]) : "")
        }
        var known = Set(references.compactMap { $0.name.hasPrefix(localPrefix) ? String($0.name.dropFirst(localPrefix.count)) : nil })
        var suggestions: [BranchSuggestion] = []
        for reference in references {
            if reference.name.hasPrefix(localPrefix) {
                guard reference.worktree.isEmpty else { continue }
                suggestions.append(BranchSuggestion(name: String(reference.name.dropFirst(localPrefix.count)), origin: .local))
            } else if reference.name.hasPrefix(remotePrefix) {
                let path = reference.name.dropFirst(remotePrefix.count)
                guard let remote = remotesByLength.first(where: { path.hasPrefix($0 + "/") }) else { continue }
                let name = String(path.dropFirst(remote.count + 1))
                guard !name.isEmpty, name != "HEAD", known.insert(name).inserted else { continue }
                suggestions.append(BranchSuggestion(name: name, origin: .remote(remote)))
            }
        }
        return suggestions
    }

    @concurrent static func existingWorktrees(project: Project) async throws -> [Worktree] {
        let output = try await read(["worktree", "list", "--porcelain", "-z"], at: project.path, timeout: 10)
        let entries = worktreeEntries(in: output, near: project.path).filter { entry in
            entry.path != project.path && !entry.isPrunable && belongs(entry.path, to: project) && FileManager.default.fileExists(atPath: entry.path)
        }
        return entries.map { entry in
            Worktree(name: entry.branch ?? URL(fileURLWithPath: entry.path).lastPathComponent, path: entry.path,
                     terminals: [TerminalRecord(name: "Terminal")])
        }
    }
}

struct GitWorktreeEntry: Equatable, Sendable {
    let path: String
    var branch: String?
    var isPrunable = false
}

struct WorktreeCreationError: LocalizedError {
    let path: String
    let branch: String
    let reason: String
    var errorDescription: String? {
        String(localized: "\(reason) Creation may be partial. Existing files are kept. Check the branch “\(branch)” and the folder \(path) before trying again.")
    }
}

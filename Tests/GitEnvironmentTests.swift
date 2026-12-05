import Foundation
import os

extension CoreTests {
    private struct Fixture {
        let applicationDirectory: URL
        let routing: EnvironmentRouting
        let environment: HekaEnvironment
        let engine: FakeContainerEngine
        let home: URL
        let started: OSAllocatedUnfairLock<[UUID]>

        var containerName: String { environment.container?.containerName ?? "" }

        func runs() -> [ContainerExec] {
            engine.calls.compactMap { if case .run(let exec) = $0 { exec } else { nil } }
        }
    }

    static func gitEnvironmentTests(root: URL) async throws {
        let folder = root.appendingPathComponent("git-environments", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let base = URL(fileURLWithPath: WorkspacePath.canonical(folder), isDirectory: true)
        defer { GitInvoker.useRouting(.shared) }
        let fixture = try await gitEnvironmentFixture(in: base.appendingPathComponent("main", isDirectory: true))
        GitInvoker.useRouting(fixture.routing)
        try await gitInvokerRoutingTests(fixture, base: base)
        try await gitInvokerFailureTests(fixture)
        try gitEnvironmentPathTests(fixture, base: base)
        try await gitEnvironmentWorktreeTests(fixture)
        try await gitEnvironmentCloneTests(fixture, base: base)
        try gitEnvironmentFolderTests(base: base)
    }

    private static func gitEnvironmentFixture(in applicationDirectory: URL) async throws -> Fixture {
        try FileManager.default.createDirectory(at: EnvironmentDisk.environmentsDirectory(in: applicationDirectory), withIntermediateDirectories: true)
        let routing = EnvironmentRouting(applicationDirectory: applicationDirectory)
        let environment = HekaEnvironment(containerNamed: "Work")
        guard let spec = environment.container else { throw WorkspaceError(message: "FAIL: container spec") }
        let home = EnvironmentDisk.home(for: environment.id, in: applicationDirectory)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Developer/repo", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".heka", isDirectory: true), withIntermediateDirectories: true)
        let engine = FakeContainerEngine(executable: applicationDirectory.appendingPathComponent("container"))
        try await engine.create(ContainerCreation(name: spec.containerName, image: spec.image))
        try await engine.start(spec.containerName)
        routing.update([EnvironmentTarget(environment: environment, spec: spec, engine: engine,
                                          pathMap: EnvironmentPathMap(hostHome: home.path), hostHome: home)])
        let started = OSAllocatedUnfairLock<[UUID]>(initialState: [])
        routing.setStarter { id in
            started.withLock { $0.append(id) }
            try await engine.start(spec.containerName)
        }
        engine.resetCalls()
        return Fixture(applicationDirectory: applicationDirectory, routing: routing, environment: environment, engine: engine, home: home, started: started)
    }

    private static func gitInvokerRoutingTests(_ fixture: Fixture, base: URL) async throws {
        let hostFolder = base.appendingPathComponent("host", isDirectory: true)
        try FileManager.default.createDirectory(at: hostFolder, withIntermediateDirectories: true)
        let version = String(decoding: try await GitInvoker.read(["--version"], at: hostFolder.path), as: UTF8.self)
        try require(version.hasPrefix("git version") && fixture.engine.calls.isEmpty, "A host path runs Git on this Mac and never touches a container")
        try require(GitInvoker.executable(named: "git", at: hostFolder.path, override: nil) == ReadCommand.executable("git"),
                    "A host path finds its CLI on this Mac")

        let repository = fixture.home.appendingPathComponent("Developer/repo", isDirectory: true)
        fixture.engine.script(["git", "status", "--porcelain"], output: " M a.txt\n")
        let status = try await GitInvoker.read(["status", "--porcelain"], at: repository.path, gitConfiguration: ["core.hooksPath": "/dev/null"])
        try require(String(decoding: status, as: UTF8.self) == " M a.txt\n", "An environment path returns the container output")
        guard let exec = fixture.runs().first else { throw WorkspaceError(message: "FAIL: no container exec") }
        try require(fixture.runs().count == 1 && exec.command == ["git", "status", "--porcelain"] && exec.user == "heka"
                    && exec.workingDirectory == "/home/heka/Developer/repo" && exec.container == fixture.containerName,
                    "An environment path runs Git as heka in the container folder")
        let variables = Dictionary(uniqueKeysWithValues: exec.environment.map { ($0.name, $0.value) })
        try require(variables["GIT_TERMINAL_PROMPT"] == "0" && variables["GIT_OPTIONAL_LOCKS"] == "0" && variables["GIT_ALLOW_PROTOCOL"] == ""
                    && variables["GIT_NO_LAZY_FETCH"] == "1" && variables["NO_COLOR"] == "1" && variables["GIT_CONFIG_COUNT"] == "2"
                    && variables["GIT_CONFIG_KEY_0"] == "core.fsmonitor" && variables["GIT_CONFIG_KEY_1"] == "core.hooksPath",
                    "Automatic reads keep the hardening variables inside the container")
        try require(fixture.started.withLock { $0.isEmpty }, "A read never starts the environment")
        try require(GitInvoker.executable(named: "gh", at: repository.path, override: nil)?.lastPathComponent == "gh", "An environment path always has its CLI")

        fixture.engine.resetCalls()
        _ = try await GitInvoker.run(["add", "--", "a.txt"], at: repository.path, timeout: 10, limit: 0, readOnly: false, overflow: .discard)
        let action = Dictionary(uniqueKeysWithValues: (fixture.runs().first?.environment ?? []).map { ($0.name, $0.value) })
        try require(action["GIT_OPTIONAL_LOCKS"] == nil && action["GIT_TERMINAL_PROMPT"] == "0" && action["GIT_CONFIG_KEY_0"] == "core.fsmonitor",
                    "Actions are not read-only inside the container either")
        try require(fixture.started.withLock { $0 } == [fixture.environment.id], "An action starts the environment first")

        let missing = EnvironmentDisk.home(for: UUID(), in: fixture.applicationDirectory).appendingPathComponent("Developer/repo")
        try FileManager.default.createDirectory(at: missing, withIntermediateDirectories: true)
        var unavailable = false
        do { _ = try await GitInvoker.read(["status"], at: missing.path) } catch is EnvironmentRoutingError { unavailable = true }
        try require(unavailable, "An environment that isn’t published is reported, not run on this Mac")

        let escape = fixture.home.appendingPathComponent("Developer/escape")
        try FileManager.default.createSymbolicLink(at: escape, withDestinationURL: hostFolder)
        fixture.engine.resetCalls()
        var refused = false
        do { _ = try await GitInvoker.read(["status"], at: escape.path) } catch is EnvironmentRoutingError { refused = true }
        var refusedAction = false
        do { try await GitInvoker.prepare(at: escape.path) } catch is EnvironmentRoutingError { refusedAction = true }
        try require(refused && refusedAction && fixture.engine.calls.isEmpty && GitInvoker.isInEnvironment(escape.path),
                    "A link planted in the home that leads to this Mac never runs Git on this Mac")
        var mailboxRefused = false
        do {
            _ = try await GitInvoker.read(["status"], at: EnvironmentDisk.mailbox(for: fixture.environment.id, in: fixture.applicationDirectory).path)
        } catch is EnvironmentRoutingError { mailboxRefused = true }
        try require(mailboxRefused, "A folder of the Environments directory outside a home never runs Git on this Mac")
        try FileManager.default.removeItem(at: escape)
        print("PASS git invoker routing")
    }

    private static func gitInvokerFailureTests(_ fixture: Fixture) async throws {
        let repository = fixture.home.appendingPathComponent("Developer/repo", isDirectory: true).path
        fixture.engine.script(["git", "log"], failure: .commandFailed(command: "exec", exitCode: 128, detail: "fatal: not a git repository\n"))
        var failure: ReadCommandError?
        do { _ = try await GitInvoker.read(["log"], at: repository) } catch let error as ReadCommandError { failure = error }
        try require(failure?.message == "fatal: not a git repository" && failure?.status == .exited(128),
                    "A Git failure keeps its message and exit status as a read command error")

        fixture.engine.script(["git", "show"], output: "0123456789")
        var overflow = false
        do { _ = try await GitInvoker.read(["show"], at: repository, limit: 5) } catch is ReadCommandError { overflow = true }
        try require(overflow, "The output limit applies to container output")
        let truncated = try await GitInvoker.readOutput(["show"], at: repository, limit: 5, overflow: .truncate)
        try require(truncated.isTruncated && String(decoding: truncated.data, as: UTF8.self) == "01234", "Truncation keeps the first bytes")
        let discarded = try await GitInvoker.run(["show"], at: repository, timeout: 10, limit: 0, readOnly: true, overflow: .discard)
        try require(discarded.isEmpty, "Discarded output is dropped")

        try await fixture.engine.stop(fixture.containerName, timeout: 1)
        var stopped: GitInvokerError?
        do { _ = try await GitInvoker.read(["status"], at: repository) } catch let error as GitInvokerError { stopped = error }
        try require(stopped == .environmentStopped("Work") && stopped?.errorDescription == String(localized: "Start Work to see its Git status."),
                    "An automatic read on a stopped environment asks to start it")
        let before = fixture.started.withLock { $0.count }
        try await GitInvoker.prepare(at: repository)
        try require(fixture.started.withLock { $0.count } == before + 1 && fixture.engine.container(fixture.containerName)?.isRunning == true,
                    "Preparing for an action starts the stopped environment")
        try await GitInvoker.prepare(at: fixture.applicationDirectory.path)
        print("PASS git invoker failures and stopped environment")
    }

    private static func gitEnvironmentPathTests(_ fixture: Fixture, base: URL) throws {
        let repository = fixture.home.appendingPathComponent("Developer/repo", isDirectory: true)
        let worktree = fixture.home.appendingPathComponent(".heka/repo-feature", isDirectory: true)
        let gitDirectory = repository.appendingPathComponent(".git", isDirectory: true)
        let registration = gitDirectory.appendingPathComponent("worktrees/repo-feature", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: gitDirectory.appendingPathComponent("objects"), withIntermediateDirectories: true)
        try fm.createDirectory(at: registration, withIntermediateDirectories: true)
        try fm.createDirectory(at: worktree, withIntermediateDirectories: true)
        try Data("ref: refs/heads/main\n".utf8).write(to: gitDirectory.appendingPathComponent("HEAD"))
        try Data("ref: refs/heads/feature\n".utf8).write(to: registration.appendingPathComponent("HEAD"))
        try Data("../..\n".utf8).write(to: registration.appendingPathComponent("commondir"))
        try Data("/home/heka/.heka/repo-feature/.git\n".utf8).write(to: registration.appendingPathComponent("gitdir"))
        try Data("gitdir: /home/heka/Developer/repo/.git/worktrees/repo-feature\n".utf8).write(to: worktree.appendingPathComponent(".git"))

        let linked = GitRepository.atRoot(worktree)
        try require(linked?.branch.name == "feature" && linked?.isLinkedWorktree == true
                    && linked?.gitDirectory.path == WorkspacePath.canonical(registration)
                    && linked?.commonDirectory.path == WorkspacePath.canonical(gitDirectory),
                    "A worktree’s gitdir pointer into the container resolves to the host folders")
        try require(GitRepository.containing(repository.path)?.branch.name == "main", "The main folder of an environment project reads its branch")
        try require(GitRepository.registeredWorktree(at: WorkspacePath.canonical(worktree), in: repository.path)?.branch.name == "feature",
                    "A worktree registration written inside the container is matched on the host")
        let hostRepository = base.appendingPathComponent("host-repo/.git", isDirectory: true)
        try fm.createDirectory(at: hostRepository.appendingPathComponent("objects"), withIntermediateDirectories: true)
        try Data("ref: refs/heads/host-secret\n".utf8).write(to: hostRepository.appendingPathComponent("HEAD"))
        let escaping = fixture.home.appendingPathComponent(".heka/escaping", isDirectory: true)
        try fm.createDirectory(at: escaping, withIntermediateDirectories: true)
        try Data("gitdir: ../../../../../../host-repo/.git\n".utf8).write(to: escaping.appendingPathComponent(".git"))
        let linking = fixture.home.appendingPathComponent(".heka/linking", isDirectory: true)
        try fm.createDirectory(at: linking, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: fixture.home.appendingPathComponent(".heka/host-git"), withDestinationURL: hostRepository)
        try Data("gitdir: /home/heka/.heka/host-git\n".utf8).write(to: linking.appendingPathComponent(".git"))
        try require(GitRepository.atRoot(escaping) == nil && GitRepository.atRoot(linking) == nil
                    && GitRepository.atRoot(base.appendingPathComponent("host-repo"))?.branch.name == "host-secret",
                    "A gitdir pointer leaving the environment's home is not a repository, while the host repository still is")

        let porcelain = "worktree /home/heka/Developer/repo\0HEAD abc\0branch refs/heads/main\0\0worktree /home/heka/.heka/repo-feature\0HEAD def\0branch refs/heads/feature\0\0"
        let entries = GitService.worktreeEntries(in: porcelain, near: repository.path)
        try require(entries.map(\.path) == [WorkspacePath.canonical(repository), WorkspacePath.canonical(worktree)] && entries.last?.branch == "feature",
                    "Worktree listings are translated to host paths")
        try require(GitService.worktreeEntries(in: "worktree /Users/me/repo\0", near: "/Users/me/repo").map(\.path) == ["/Users/me/repo"],
                    "Host listings are left alone")
        let foreign = "worktree /etc\0HEAD abc\0branch refs/heads/stolen\0\0" + porcelain
        let kept = GitService.worktreeEntries(in: foreign, near: repository.path)
        try require(kept.map(\.path) == entries.map(\.path) && !kept.contains { $0.branch == "stolen" },
                    "A worktree outside the environment's mounts is dropped with its fields")
        try require(GitInvoker.hostPath(forContainer: "/etc", near: repository.path) == nil
                    && GitInvoker.containerPath(forHost: base.path, near: repository.path) == nil,
                    "Paths that don't map are never passed through as they are")

        let other = HekaEnvironment(containerNamed: "Unpublished")
        let otherHome = EnvironmentDisk.home(for: other.id, in: fixture.applicationDirectory)
        try fm.createDirectory(at: otherHome.appendingPathComponent("Developer"), withIntermediateDirectories: true)
        let expected = URL(fileURLWithPath: otherHome.path).standardizedFileURL.path
        try require(GitInvoker.hostPath(forContainer: "/home/heka/x/", near: otherHome.appendingPathComponent("Developer").path) == expected + "/x/",
                    "An environment that isn’t published yet still maps its paths")
        try require(GitInvoker.containerPath(forHost: base.path, near: base.path) == base.path, "Host paths are never translated")
        try require(GitInvoker.worktreesDirectory(forProjectAt: repository.path, default: base) == fixture.home.appendingPathComponent(".heka", isDirectory: true),
                    "An environment project creates worktrees in the environment")
        try require(GitInvoker.worktreesDirectory(forProjectAt: base.path, default: base) == base, "A host project keeps the Settings folder")
        let parent = RepositoryCloneRequest.defaultParent(remembered: base.path, environmentHome: fixture.home)
        try require(parent.path == fixture.home.appendingPathComponent("Developer").path
                    && RepositoryCloneRequest.defaultParent(remembered: base.path, environmentHome: base).path == base.path,
                    "The clone destination defaults to the environment’s Developer folder")
        print("PASS git environment paths")
    }

    private static func gitEnvironmentWorktreeTests(_ fixture: Fixture) async throws {
        let repository = fixture.home.appendingPathComponent("Developer/repo", isDirectory: true)
        let project = Project(url: repository, terminals: [TerminalRecord(name: "Terminal")], environmentID: fixture.environment.id)
        let settingsFolder = fixture.applicationDirectory.appendingPathComponent("Settings Worktrees", isDirectory: true)
        fixture.engine.resetCalls()
        let worktree = try await GitService.createWorktree(project: project, branch: "topic", root: settingsFolder)
        let folder = fixture.home.appendingPathComponent(".heka/repo-topic", isDirectory: true)
        try require(worktree.path == WorkspacePath.canonical(folder), "A worktree of an environment project is created in the environment")
        try require(!FileManager.default.fileExists(atPath: settingsFolder.path), "The Settings worktree folder isn’t used for environment projects")
        let add = fixture.runs().last
        try require(add?.command == ["git", "worktree", "add", "-b", "topic", "/home/heka/.heka/repo-topic", "HEAD"]
                    && add?.workingDirectory == "/home/heka/Developer/repo", "Worktree creation runs in the container with container paths")
        try require(fixture.runs().allSatisfy { $0.user == "heka" }, "Every Git command runs as heka")

        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await GitService.removeWorktree(project: project, path: folder.path)
        try require(fixture.runs().last?.command == ["git", "worktree", "remove", "--force", "/home/heka/.heka/repo-topic"],
                    "Worktree removal passes the container path")

        let fm = FileManager.default
        let worktrees = fixture.home.appendingPathComponent(".heka", isDirectory: true)
        let parked = fixture.home.appendingPathComponent(".heka-parked", isDirectory: true)
        let outside = fixture.applicationDirectory.deletingLastPathComponent().appendingPathComponent("outside-worktrees", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.moveItem(at: worktrees, to: parked)
        try fm.createSymbolicLink(at: worktrees, withDestinationURL: outside)
        var escaped = false
        do { _ = try await GitService.createWorktree(project: project, branch: "escape", root: settingsFolder) } catch is WorktreeCreationError { escaped = true }
        try fm.removeItem(at: worktrees)
        try fm.moveItem(at: parked, to: worktrees)
        try require(escaped, "A worktree that lands outside the environment through a planted link is refused")

        let listed = fixture.home.appendingPathComponent(".heka/repo-listed", isDirectory: true)
        try fm.createDirectory(at: listed, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside.appendingPathComponent("repo-outside"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: fixture.home.appendingPathComponent(".heka/repo-linked"), withDestinationURL: outside.appendingPathComponent("repo-outside"))
        fixture.engine.script(["git", "worktree", "list", "--porcelain", "-z"],
                              output: "worktree /home/heka/Developer/repo\0branch refs/heads/main\0\0worktree /home/heka/.heka/repo-listed\0branch refs/heads/listed\0\0"
                                + "worktree /home/heka/.heka/repo-linked\0branch refs/heads/linked\0\0worktree /Users\0branch refs/heads/host\0\0")
        let existing = try await GitService.existingWorktrees(project: project)
        try require(existing.map(\.path) == [WorkspacePath.canonical(listed)],
                    "Existing worktrees outside the environment are never adopted: \(existing.map(\.path))")
        print("PASS git environment worktrees")
    }

    private static func gitEnvironmentCloneTests(_ fixture: Fixture, base: URL) async throws {
        let log = base.appendingPathComponent("container-arguments.txt")
        let script = base.appendingPathComponent("container")
        try Data("#!/bin/sh\nprintf '%s\\n' \"$@\" > '\(log.path)'\necho 'Receiving objects: 100% (3/3), done.' >&2\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let engine = FakeContainerEngine(executable: script)
        guard let spec = fixture.environment.container else { return }
        try await engine.create(ContainerCreation(name: spec.containerName, image: spec.image))
        try await engine.start(spec.containerName)
        fixture.routing.update([EnvironmentTarget(environment: fixture.environment, spec: spec, engine: engine,
                                                  pathMap: EnvironmentPathMap(hostHome: fixture.home.standardizedFileURL.path),
                                                  hostHome: fixture.home)])
        let parent = fixture.home.appendingPathComponent("Developer", isDirectory: true)
        let request = RepositoryCloneRequest(source: "https://example.com/team/tool.git", parent: parent, name: "tool")
        let sawProgress = OSAllocatedUnfairLock(initialState: false)
        let cloned = try await RepositoryCloneService.clone(request) { _ in sawProgress.withLock { $0 = true } }
        let arguments = String(decoding: try Data(contentsOf: log), as: UTF8.self).split(separator: "\n").map(String.init)
        try require(Array(arguments.suffix(7)) == [spec.containerName, "git", "clone", "--progress", "--", "https://example.com/team/tool.git", "/home/heka/Developer/tool"]
                    && Array(arguments.prefix(5)) == ["exec", "-u", "heka", "-w", "/home/heka/Developer"],
                    "A clone inside an environment runs git clone in the container")
        try require(arguments.contains("GIT_TERMINAL_PROMPT=0") && !arguments.contains { $0.hasPrefix("PATH=") }, "The clone uses the environment’s own PATH")
        try require(cloned.path == WorkspacePath.canonical(parent.appendingPathComponent("tool")) && sawProgress.withLock { $0 },
                    "The clone returns the host folder and reports progress")
        print("PASS git environment clone")
    }

    private static func gitEnvironmentFolderTests(base: URL) throws {
        let applicationDirectory = base.appendingPathComponent("folders", isDirectory: true)
        let withFolder = UUID(), without = UUID()
        let fm = FileManager.default
        try fm.createDirectory(at: EnvironmentDisk.home(for: withFolder, in: applicationDirectory).appendingPathComponent(".heka"), withIntermediateDirectories: true)
        try fm.createDirectory(at: EnvironmentDisk.home(for: without, in: applicationDirectory), withIntermediateDirectories: true)
        try fm.createDirectory(at: EnvironmentDisk.environmentsDirectory(in: applicationDirectory).appendingPathComponent("not-an-environment"), withIntermediateDirectories: true)
        let folders = EnvironmentDisk.worktreeFolders(for: [withFolder, HekaEnvironment.mainID], in: applicationDirectory)
        try require(folders == [EnvironmentDisk.home(for: withFolder, in: applicationDirectory).appendingPathComponent(".heka", isDirectory: true)],
                    "Each container environment's worktree folder is scanned, This Mac has none")
        try require(EnvironmentDisk.worktreeFolders(for: [], in: base.appendingPathComponent("none", isDirectory: true)).isEmpty, "No environments, no folders")
        print("PASS git environment worktree folders")
    }
}

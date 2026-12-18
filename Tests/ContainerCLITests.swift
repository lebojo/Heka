import Foundation

enum ContainerCLITests {
    static func run() throws {
        try runParserParity()
        try runScoping()
        try runDirectoryTranslation()
        try runEnvironmentSkill()
        try runPresentedPaths()
        try runMailboxHardening()
        try runFinishedRequests()
        try runClientInstallHardening()
        try runClientScript()
    }

    private static func runPresentedPaths() throws {
        let home = "/host/home"
        let scope = BridgeScope(environmentID: environmentID, pathMap: EnvironmentPathMap(hostHome: home))
        var project = worktreeProject(home + "/Developer/app", environment: environmentID)
        project.worktrees.append(Worktree(name: "topic", path: home + "/.heka/app-topic"))
        let folder = ProjectFolder(name: "Imported", sourcePath: home + "/Developer", environmentID: environmentID)
        let response = BridgeResponse(ok: true, path: home + "/.heka/app-topic",
                                      workspace: Workspace(folders: [folder], projects: [project]))
        let presented = scope.presented(response)
        try CoreTests.require(presented.path == "/home/heka/.heka/app-topic"
                              && presented.workspace?.projects.first?.path == "/home/heka/Developer/app"
                              && presented.workspace?.projects.first?.worktrees.map(\.path) == ["/home/heka/Developer/app", "/home/heka/.heka/app-topic"]
                              && presented.workspace?.folders.first?.sourcePath == "/home/heka/Developer",
                              "Responses inside an environment carry the container's paths")
        try CoreTests.require(scope.presented(presented).path == presented.path, "Presenting twice changes nothing")
        try CoreTests.require(BridgeScope.host.presented(response).path == response.path
                              && BridgeScope.host.presented(response).workspace == response.workspace, "This Mac keeps its paths")
        print("PASS container responses use container paths")
    }

    private static func runMailboxHardening() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("heka-mailbox-\(UUID().uuidString)")
        let mailbox = root.appendingPathComponent("mailbox", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: mailbox, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let real = UUID(), linked = UUID(), folder = UUID()
        try Data("{}".utf8).write(to: mailbox.appendingPathComponent("\(real.uuidString).request"))
        try Data("secret".utf8).write(to: outside.appendingPathComponent("secret.txt"))
        try fm.createSymbolicLink(at: mailbox.appendingPathComponent("\(linked.uuidString).request"), withDestinationURL: outside.appendingPathComponent("secret.txt"))
        try fm.createDirectory(at: mailbox.appendingPathComponent("\(folder.uuidString).request"), withIntermediateDirectories: true)
        try CoreTests.require(ContainerMailbox.pendingRequests(in: mailbox).map(\.id) == [real], "Only regular request files are picked up")

        let old = Date.now.addingTimeInterval(-(BridgeRequest.longestResponseTimeout + 120))
        let staleFile = mailbox.appendingPathComponent("\(UUID().uuidString).stdout")
        let staleFolder = mailbox.appendingPathComponent("\(UUID().uuidString).tmp", isDirectory: true)
        try Data("x".utf8).write(to: staleFile)
        try fm.createDirectory(at: staleFolder, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: staleFolder.appendingPathComponent("inside"))
        for item in [staleFile, staleFolder] { try fm.setAttributes([.modificationDate: old], ofItemAtPath: item.path) }
        ContainerMailbox.removeStale(in: mailbox, keeping: [])
        try CoreTests.require(!fm.fileExists(atPath: staleFile.path) && fm.fileExists(atPath: staleFolder.appendingPathComponent("inside").path)
                              && fm.fileExists(atPath: outside.appendingPathComponent("secret.txt").path),
                              "Stale files are removed, a guest folder never is")
        for index in 0..<(ContainerMailbox.scanLimit + 10) {
            try Data().write(to: mailbox.appendingPathComponent("junk-\(index)"))
        }
        try CoreTests.require(ContainerMailbox.pendingRequests(in: mailbox).count <= 1, "A flooded mailbox is scanned up to a limit")
        print("PASS container mailbox hardening")
    }

    private static func runFinishedRequests() throws {
        let fm = FileManager.default
        let mailbox = fm.temporaryDirectory.appendingPathComponent("heka-finished-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: mailbox, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mailbox) }
        let done = UUID(), waiting = UUID(), elsewhere = UUID()
        for id in [done, waiting] { try Data("{}".utf8).write(to: mailbox.appendingPathComponent("\(id.uuidString).request")) }
        let scanned = ContainerMailbox.pendingRequests(in: mailbox)
        var finished = ContainerMailbox.Finished()
        finished.insert(done, in: environmentID)
        try ContainerMailbox.reply("real\n", exitCode: 0, to: done, in: mailbox)
        try fm.removeItem(at: mailbox.appendingPathComponent("\(done.uuidString).request"))
        try CoreTests.require(finished.unfinished(scanned, in: environmentID).map(\.id) == [waiting],
                              "A request that finished after the scan is never started again")
        try CoreTests.require(finished.unfinished(scanned, in: elsewhere).count == 2, "Finished requests are tracked per environment")
        try CoreTests.require(ContainerMailbox.isMissing(mailbox.appendingPathComponent("\(done.uuidString).request"))
                              && !ContainerMailbox.isMissing(mailbox.appendingPathComponent("\(waiting.uuidString).request")),
                              "A request removed once answered is seen as missing, so its reply is kept")
        try CoreTests.require((try? String(contentsOf: mailbox.appendingPathComponent("\(done.uuidString).stdout"), encoding: .utf8)) == "real\n",
                              "The real reply stays in place")
        let rescanned = ContainerMailbox.pendingRequests(in: mailbox)
        try CoreTests.require(finished.unfinished(rescanned, in: environmentID).map(\.id) == [waiting]
                              && finished.unfinished(scanned, in: environmentID).count == 2,
                              "Finished requests are forgotten once their file is gone")
        print("PASS container finished requests")
    }

    private static func runClientInstallHardening() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("heka-client-links-\(UUID().uuidString)")
        let mailbox = root.appendingPathComponent("mailbox", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        try fm.createDirectory(at: mailbox, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try fm.createSymbolicLink(at: mailbox.appendingPathComponent("bin"), withDestinationURL: outside)
        try ContainerClient.install(in: mailbox)
        let binType = try fm.attributesOfItem(atPath: mailbox.appendingPathComponent("bin").path)[.type] as? FileAttributeType
        try CoreTests.require(binType == .typeDirectory && (try? fm.contentsOfDirectory(atPath: outside.path))?.isEmpty == true,
                              "A bin link planted by the guest is replaced, never followed")

        let target = outside.appendingPathComponent("victim")
        try Data("host".utf8).write(to: target)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        let script = mailbox.appendingPathComponent("bin/heka")
        try fm.removeItem(at: script)
        try fm.createSymbolicLink(at: script, withDestinationURL: target)
        try ContainerClient.install(in: mailbox)
        let attributes = try fm.attributesOfItem(atPath: script.path)
        let victim = try fm.attributesOfItem(atPath: target.path)
        try CoreTests.require(attributes[.type] as? FileAttributeType == .typeRegular && attributes[.posixPermissions] as? Int == 0o755
                              && victim[.posixPermissions] as? Int == 0o600 && (try? String(contentsOf: target, encoding: .utf8)) == "host",
                              "A heka link planted by the guest is replaced and its target keeps its content and permissions")
        let binContents = try fm.contentsOfDirectory(atPath: mailbox.appendingPathComponent("bin").path)
        try CoreTests.require(binContents == ["heka"], "No temporary file is left")
        print("PASS container client install hardening")
    }

    private static let environmentID = UUID()
    private static let otherEnvironmentID = UUID()

    private static func normalized(_ request: BridgeRequest) throws -> String {
        var request = request
        request.id = UUID(uuid: (1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1))
        request.callerProcessID = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(request), as: UTF8.self)
    }

    private static func container(_ argv: [String], directory: String? = "/home/heka/app", environment: [String: String] = [:], stdin: String? = nil) -> ContainerRequest {
        ContainerRequest(version: 1, argv: argv, directory: directory, terminalID: environment["HEKA_TERMINAL_ID"],
                         projectID: environment["HEKA_PROJECT_ID"], worktreeID: environment["HEKA_WORKTREE_ID"], stdin: stdin,
                         format: environment["HEKA_FORMAT"])
    }

    private static func runParserParity() throws {
        let scope = BridgeScope(environmentID: environmentID, pathMap: EnvironmentPathMap(hostHome: "/host/home"))
        let ids = (0..<4).map { _ in UUID().uuidString }
        let environment = ["HEKA_PROJECT_ID": ids[0], "HEKA_WORKTREE_ID": ids[1], "HEKA_TERMINAL_ID": ids[2]]
        let commands: [[String]] = [
            ["list"],
            ["project", "add", "/home/heka/Developer/app"],
            ["project", "add", "relative/app"],
            ["terminal", "create", "--name", "Review", "--", "claude", "Review it", "-n"],
            ["terminal", "create", "--project", ids[3]],
            ["worktree", "create", "--branch", "feature/x", "--group", "Stack", "--", "codex", "go"],
            ["worktree", "delete", "--worktree", ids[3], "--delete-branch", "--force"],
            ["terminal", "send", "--terminal", ids[3], "--enter", "--", "hello", "world"],
            ["terminal", "send", "--terminal", ids[3], "--key", "escape", "--key", "enter"],
            ["terminal", "read", "--terminal", ids[3], "--lines", "20"],
            ["terminal", "read", "--terminal", ids[3], "--reply"],
            ["terminal", "wait", "--terminal", ids[3], "--idle", "3", "--timeout", "30"],
            ["terminal", "close", "--terminal", ids[3], "--force"],
            ["group", "create", "--name", "Stack", "--worktree", ids[3]],
            ["group", "add", "--group", "Stack", "--worktree", ids[3]],
            ["group", "delete", "--group", ids[3]]
        ]
        for argv in commands {
            let native = try AgentCLI.parse(argv, environment: environment, currentDirectory: "/home/heka/app")
            var expected = native
            expected.directory = "/host/home/app"
            if expected.action == "project.add" { expected.path = try scope.projectPath(native.path ?? "") }
            guard case .request(let request, _) = container(argv, environment: environment).outcome(id: native.id, scope: scope) else {
                throw WorkspaceError(message: "FAIL: container request \(argv) was not parsed")
            }
            let actualJSON = try normalized(request)
            let expectedJSON = try normalized(expected)
            try CoreTests.require(actualJSON == expectedJSON, "A container request parses like the native CLI: \(argv.prefix(2))")
        }
        let relative = try AgentCLI.parse(["project", "add", "relative/app"], environment: [:], currentDirectory: "/home/heka/app")
        try CoreTests.require(relative.path == "/home/heka/app/relative/app", "A relative project path starts from the caller's folder")

        guard case .output(let help, let code) = container([]).outcome(id: UUID(), scope: scope),
              help == AgentCLI.help + "\n", code == 0 else { throw WorkspaceError(message: "FAIL: container help") }
        guard case .output(let failure, let failureCode) = container(["bogus"]).outcome(id: UUID(), scope: scope),
              failureCode == 1, failure.contains("Unknown command") else { throw WorkspaceError(message: "FAIL: container usage error") }
        guard case .request(let input, _) = container(["terminal", "send", "--terminal", ids[3], "--stdin"], stdin: "a\nb\n").outcome(id: UUID(), scope: scope) else {
            throw WorkspaceError(message: "FAIL: container stdin")
        }
        try CoreTests.require(input.text == "a\nb", "A container's standard input loses only its final line break")
        guard case .request(let prompt, _) = container(["agent", "create", "--agent", "claude", "--stdin"], stdin: "Review\n").outcome(id: UUID(), scope: scope) else {
            throw WorkspaceError(message: "FAIL: container agent create stdin")
        }
        try CoreTests.require(prompt.text == "Review", "heka agent create --stdin reads the prompt in a container")
        guard case .request(let flagged, let flaggedFormat) = container(["--format", "toon", "list"]).outcome(id: UUID(), scope: scope),
              case .request(_, let variableFormat) = container(["list"], environment: ["HEKA_FORMAT": "toon"]).outcome(id: UUID(), scope: scope),
              case .request(_, let overridden) = container(["--format", "json", "list"], environment: ["HEKA_FORMAT": "toon"]).outcome(id: UUID(), scope: scope) else {
            throw WorkspaceError(message: "FAIL: container format")
        }
        try CoreTests.require(flagged.action == "list" && flaggedFormat == .toon && variableFormat == .toon && overridden == .json,
                              "A container request honours --format and HEKA_FORMAT, the flag winning")
        guard case .output(let badFormat, 1) = container(["--format", "xml", "list"]).outcome(id: UUID(), scope: scope),
              badFormat.contains("Unknown format") else { throw WorkspaceError(message: "FAIL: container unknown format") }
        guard case .request(let outside, _) = container(["terminal", "create"], directory: "/etc").outcome(id: UUID(), scope: scope) else {
            throw WorkspaceError(message: "FAIL: container outside folder")
        }
        try CoreTests.require(outside.directory == nil, "A folder outside the environment's mounts is not translated")
        print("PASS container argv parser parity")
    }

    private static func worktreeProject(_ path: String, environment: UUID?) -> Project {
        var project = Project(url: URL(fileURLWithPath: path), environmentID: environment)
        project.worktrees[0].terminals = [TerminalRecord(name: "Terminal")]
        project.worktreeGroups = [WorktreeGroup(name: "Stack")]
        return project
    }

    private static func runScoping() throws {
        let main = worktreeProject("/tmp/scope-main", environment: nil)
        let first = worktreeProject("/tmp/scope-first", environment: environmentID)
        let second = worktreeProject("/tmp/scope-second", environment: otherEnvironmentID)
        let folder = ProjectFolder(name: "Secret")
        let environmentFolder = ProjectFolder(name: "Inside", environmentID: environmentID)
        var inFolder = worktreeProject("/tmp/scope-folder", environment: nil)
        inFolder.folderID = folder.id
        let state = Workspace(folders: [folder, environmentFolder], projects: [main, first, second, inFolder])
        let scope = BridgeScope(environmentID: environmentID, pathMap: .identity)
        let otherScope = BridgeScope(environmentID: otherEnvironmentID, pathMap: .identity)

        try CoreTests.require(scope.workspace(state).projects.map(\.id) == [first.id], "An environment sees only its projects")
        try CoreTests.require(scope.workspace(state).folders.isEmpty && scope.workspace(state).environmentViews.isEmpty, "An environment sees no folder of This Mac")
        try CoreTests.require(otherScope.workspace(state).projects.map(\.id) == [second.id], "Another environment sees only its own projects")
        try CoreTests.require(BridgeScope.host.workspace(state).projects.map(\.id) == [main.id, inFolder.id], "This Mac sees only its projects")
        try CoreTests.require(BridgeScope.host.workspace(state).folders.map(\.id) == [folder.id], "This Mac keeps its folders, never an environment's")

        let hostTerminal = main.worktrees[0].terminals[0].id
        let firstTerminal = first.worktrees[0].terminals[0].id
        let projects = state.projects
        let context = { (id: UUID) in TerminalContext(terminalID: id, in: projects) }
        try CoreTests.require(scope.context(context(firstTerminal)) != nil, "An environment reaches its own terminals")
        try CoreTests.require(scope.context(context(hostTerminal)) == nil && scope.context(context(second.worktrees[0].terminals[0].id)) == nil,
                              "An environment can't reach the terminals of This Mac or of another environment")
        try CoreTests.require(BridgeScope.host.context(context(firstTerminal)) == nil && BridgeScope.host.context(context(hostTerminal)) != nil,
                              "This Mac can't reach an environment's terminals")
        try CoreTests.require(scope.workspace(state).location(containing: "/tmp/scope-main") == nil
                              && scope.workspace(state).location(containing: "/tmp/scope-first/sub")?.projectID == first.id,
                              "A folder resolves only to a project of the scope")
        let outsideGroup = try? scope.workspace(state).worktreeGroup(second.worktreeGroups[0].id.uuidString, in: nil)
        try CoreTests.require(outsideGroup == nil, "A group of another environment can't be found")
        let workspaceID = UUID()
        var local = worktreeProject("/tmp/scope-local", environment: nil)
        local.workspaceID = workspaceID
        let localFolder = ProjectFolder(name: "Clients", workspaceID: workspaceID)
        let withLocal = Workspace(folders: [folder, localFolder], projects: [main, local, first])
        let localScope = BridgeScope.workspace(workspaceID)
        try CoreTests.require(localScope.workspace(withLocal).projects.map(\.id) == [local.id] && localScope.workspace(withLocal).folders.map(\.id) == [localFolder.id],
                              "A caller in a local workspace reaches only that workspace")
        try CoreTests.require(BridgeScope.host.workspace(withLocal).projects.map(\.id) == [main.id] && BridgeScope.host.workspace(withLocal).folders.map(\.id) == [folder.id],
                              "A caller on This Mac does not reach a local workspace")
        try CoreTests.require(localScope.isHost && BridgeScope.host.isHost && !scope.isHost, "A local workspace keeps host paths and routing")
        let localContext = TerminalContext(terminalID: local.worktrees[0].terminals[0].id, in: [main, local])
        try CoreTests.require(localScope.context(localContext) != nil && BridgeScope.host.context(localContext) == nil
                              && localScope.context(context(hostTerminal)) == nil, "Terminals of a local workspace are reachable from it only")
        try CoreTests.require(localScope.presented(BridgeResponse(ok: true, path: "/tmp/scope-local")).path == "/tmp/scope-local", "A local workspace sees real paths")
        print("PASS container scoping")
    }

    private static func runDirectoryTranslation() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("heka-env-home-\(UUID().uuidString)")
        let home = root.appendingPathComponent("home")
        try fm.createDirectory(at: home.appendingPathComponent("Developer/app"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent("escape"), withDestinationURL: fm.temporaryDirectory)
        defer { try? fm.removeItem(at: root) }
        let scope = BridgeScope(environmentID: environmentID, pathMap: EnvironmentPathMap(hostHome: home.path))
        let app = WorkspacePath.canonical(home.appendingPathComponent("Developer/app"))
        let translated = try scope.projectPath("/home/heka/Developer/app")
        let homePath = try scope.projectPath("/home/heka")
        try CoreTests.require(translated == app, "A container project path becomes a host path")
        try CoreTests.require(homePath == WorkspacePath.canonical(home), "The container home is a valid project folder")
        for path in ["/etc", "/home/heka/../..", "/Users", "/home/heka/escape", "relative"] {
            do { _ = try scope.projectPath(path); throw WorkspaceError(message: "FAIL: \(path) accepted") }
            catch is WorkspaceError { continue }
        }
        try CoreTests.require(scope.hostDirectory(forContainer: "/home/heka/Developer") == home.path + "/Developer" && scope.hostDirectory(forContainer: "/opt") == nil,
                              "A caller folder is translated through the path map")
        let hostPath = try BridgeScope.host.projectPath("/anywhere")
        try CoreTests.require(hostPath == "/anywhere", "This Mac keeps its project paths")
        print("PASS container directory translation")
    }

    private static func runEnvironmentSkill() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("heka-env-skill-\(UUID().uuidString)")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let skill = { (version: Int) in "---\nname: heka\nmetadata:\n  version: \"\(version)\"\n---\nv\(version)\n" }
        let read = { (relative: String) in try? String(contentsOf: home.appendingPathComponent(relative + "/SKILL.md"), encoding: .utf8) }
        try AgentSkillInstaller.installInEnvironmentHome(home, content: skill(2))
        try CoreTests.require(AgentSkillInstaller.environmentSkillDirectories(of: "heka").allSatisfy { read($0) == skill(2) }, "The skill is copied into an environment's home")
        let isLink = (try? fm.destinationOfSymbolicLink(atPath: home.appendingPathComponent(".claude/skills/heka").path)) != nil
        try CoreTests.require(!isLink, "The environment skill is a copy, not a link")
        try AgentSkillInstaller.installInEnvironmentHome(home, content: skill(1))
        try CoreTests.require(AgentSkillInstaller.environmentSkillDirectories(of: "heka").allSatisfy { read($0) == skill(2) }, "An environment skill is never downgraded")
        try AgentSkillInstaller.installInEnvironmentHome(home, content: skill(3))
        try CoreTests.require(AgentSkillInstaller.environmentSkillDirectories(of: "heka").allSatisfy { read($0) == skill(3) }, "An older environment skill is updated")
        try AgentSkillInstaller.installInEnvironmentHome(home, name: "heka-orchestration", content: skill(1))
        try CoreTests.require(AgentSkillInstaller.environmentSkillDirectories(of: "heka-orchestration").allSatisfy { read($0) == skill(1) }
                              && AgentSkillInstaller.environmentSkillDirectories(of: "heka").allSatisfy { read($0) == skill(3) },
                              "Each skill is copied into its own folder of an environment's home")

        let target = home.appendingPathComponent("target")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        let linked = fm.temporaryDirectory.appendingPathComponent("heka-env-skill-\(UUID().uuidString)")
        try fm.createDirectory(at: linked, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: linked) }
        try fm.createSymbolicLink(at: linked.appendingPathComponent(".agents"), withDestinationURL: target)
        try AgentSkillInstaller.installInEnvironmentHome(linked, content: skill(1))
        try CoreTests.require(!fm.fileExists(atPath: target.appendingPathComponent("skills").path), "The skill never follows a link planted in an environment's home")

        let planted = fm.temporaryDirectory.appendingPathComponent("heka-env-skill-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: planted) }
        let plantedSkill = planted.appendingPathComponent(".agents/skills/heka/SKILL.md")
        try fm.createDirectory(at: plantedSkill.deletingLastPathComponent(), withIntermediateDirectories: true)
        let hostSkill = target.appendingPathComponent("SKILL.md")
        try Data(skill(9).utf8).write(to: hostSkill)
        try fm.createSymbolicLink(at: plantedSkill, withDestinationURL: hostSkill)
        try AgentSkillInstaller.installInEnvironmentHome(planted, content: skill(4))
        try CoreTests.require((try? String(contentsOf: plantedSkill, encoding: .utf8)) == skill(4)
                              && (try? String(contentsOf: hostSkill, encoding: .utf8)) == skill(9),
                              "An installed skill linked out of the home is never read, and is replaced")
        let oversized = planted.appendingPathComponent(".claude/skills/heka/SKILL.md")
        try fm.createDirectory(at: oversized.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((skill(9) + String(repeating: "x", count: AgentSkillInstaller.environmentSkillLimit)).utf8).write(to: oversized)
        try AgentSkillInstaller.installInEnvironmentHome(planted, content: skill(4))
        try CoreTests.require((try? String(contentsOf: oversized, encoding: .utf8)) == skill(4), "An oversized installed skill isn't read")
        print("PASS environment skill install")
    }

    private final class Responder: @unchecked Sendable {
        let mailbox: URL
        let acceptsOnly: Bool
        private let running = NSLock()
        private var stopped = false
        private var thread: Thread?

        init(mailbox: URL, acceptsOnly: Bool = false) {
            self.mailbox = mailbox
            self.acceptsOnly = acceptsOnly
        }

        func start() {
            let thread = Thread { [self] in
                let scope = BridgeScope(environmentID: environmentID, pathMap: EnvironmentPathMap(hostHome: "/host/home"))
                while !isStopped {
                    for pending in ContainerMailbox.pendingRequests(in: mailbox) {
                        guard let data = try? BridgeMailbox.contents(of: pending.file, as: .request),
                              let request = try? JSONDecoder().decode(ContainerRequest.self, from: data) else { continue }
                        try? FileManager.default.removeItem(at: pending.file)
                        ContainerMailbox.accept(pending.id, timeout: acceptsOnly ? 1 : 30, in: mailbox)
                        if acceptsOnly { continue }
                        switch request.outcome(id: pending.id, scope: scope) {
                        case .output(let text, let code):
                            try? ContainerMailbox.reply(text, exitCode: code, to: pending.id, in: mailbox)
                        case .request(let bridge, _):
                            let message = [bridge.name ?? "-", bridge.command.joined(separator: "\u{1f}"), bridge.text ?? "-", bridge.directory ?? "-"].joined(separator: "\u{1e}")
                            let response = BridgeResponse(ok: bridge.force != true, message: message)
                            let output = String(decoding: (try? JSONEncoder().encode(response)) ?? Data(), as: UTF8.self) + "\n"
                            try? ContainerMailbox.reply(output, exitCode: response.ok ? 0 : 1, to: pending.id, in: mailbox)
                        }
                    }
                    Thread.sleep(forTimeInterval: 0.02)
                }
            }
            self.thread = thread
            thread.start()
        }

        func stop() {
            running.lock()
            stopped = true
            running.unlock()
        }

        private var isStopped: Bool {
            running.lock()
            defer { running.unlock() }
            return stopped
        }
    }

    private struct Run {
        let output: String
        let status: Int32
    }

    private static func execute(_ shell: String, script: URL, mailbox: URL, arguments: [String], input: String = "", environment: [String: String] = [:]) throws -> Run {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = [script.path] + arguments
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        process.environment = ["HEKA_INSTANCE": mailbox.path, "PATH": "/usr/bin:/bin"].merging(environment) { $1 }
        let output = Pipe()
        let standardInput = Pipe()
        process.standardOutput = output
        process.standardInput = standardInput
        try process.run()
        standardInput.fileHandleForWriting.write(Data(input.utf8))
        try standardInput.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(output: String(decoding: data, as: UTF8.self), status: process.terminationStatus)
    }

    private static func message(of run: Run) throws -> [String] {
        let response = try JSONDecoder().decode(BridgeResponse.self, from: Data(run.output.utf8))
        return (response.message ?? "").components(separatedBy: "\u{1e}")
    }

    private static func runClientScript() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("heka-client-\(UUID().uuidString)")
        let mailbox = root.appendingPathComponent("mailbox")
        try fm.createDirectory(at: mailbox, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try ContainerClient.install(in: mailbox)
        let script = mailbox.appendingPathComponent("bin/heka")
        let permissions = (try fm.attributesOfItem(atPath: script.path))[.posixPermissions] as? Int
        let installed = try String(contentsOf: script, encoding: .utf8)
        try CoreTests.require(permissions == 0o755 && installed == ContainerClient.script, "The client script is installed executable")
        try ContainerClient.install(in: mailbox)

        var shells = ["/bin/sh"]
        for candidate in ["/bin/dash", "/usr/bin/dash", "/usr/bin/busybox", "/opt/homebrew/bin/dash"] where fm.isExecutableFile(atPath: candidate) && !shells.contains(candidate) {
            shells.append(candidate)
        }
        for shell in shells {
            let check = Process()
            check.executableURL = URL(fileURLWithPath: shell)
            check.arguments = shell.hasSuffix("busybox") ? ["sh", "-n", script.path] : ["-n", script.path]
            try check.run()
            check.waitUntilExit()
            try CoreTests.require(check.terminationStatus == 0, "The client script is valid POSIX sh for \(shell)")
        }

        let responder = Responder(mailbox: mailbox)
        responder.start()
        defer { responder.stop() }
        for shell in shells where !shell.hasSuffix("busybox") {
            let help = try execute(shell, script: script, mailbox: mailbox, arguments: ["--help"])
            try CoreTests.require(help.output == AgentCLI.help + "\n" && help.status == 0, "The client prints the native help (\(shell))")
            let empty = try execute(shell, script: script, mailbox: mailbox, arguments: [])
            try CoreTests.require(empty.output == help.output && empty.status == 0, "The client without arguments prints the help")
            let unknown = try execute(shell, script: script, mailbox: mailbox, arguments: ["bogus"])
            try CoreTests.require(unknown.status == 1 && unknown.output.contains("\"ok\":false") && unknown.output.contains("Unknown command"), "A usage error exits 1 with JSON")

            let name = "a\"b\\c\td\re é 😀 \u{1}\u{7f} 100% $HOME `x` 'q'"
            let arguments = ["terminal", "create", "--name", name, "--", "-n", "--flag", "x y", "multi\nline\n", "", "-"]
            let run = try execute(shell, script: script, mailbox: mailbox, arguments: arguments, environment: ["HEKA_TERMINAL_ID": UUID().uuidString])
            let parts = try message(of: run)
            try CoreTests.require(run.status == 0 && parts[0] == name, "Quotes, backslashes, tabs, control characters and Unicode survive the client (\(shell))")
            try CoreTests.require(parts[1] == ["-n", "--flag", "x y", "multi\nline\n", "", "-"].joined(separator: "\u{1f}"), "Arguments starting with a dash and empty or multiline arguments are preserved")
            try CoreTests.require(parts[3] == "-", "A caller folder outside the environment's mounts is dropped")

            let text = "line one\n\ttabbed \"quoted\" \\ é 😀\n\nlast"
            let input = try execute(shell, script: script, mailbox: mailbox, arguments: ["terminal", "send", "--terminal", UUID().uuidString, "--stdin"], input: text + "\n")
            let typed = try message(of: input)[2]
            try CoreTests.require(typed == text, "--stdin is sent byte for byte, without its final line break (\(shell))")
            let prompt = try execute(shell, script: script, mailbox: mailbox, arguments: ["agent", "create", "--agent", "claude", "--stdin"], input: text + "\n")
            let promptText = try message(of: prompt)[2]
            try CoreTests.require(promptText == text, "heka agent create --stdin sends the standard input (\(shell))")
            let badFormat = try execute(shell, script: script, mailbox: mailbox, arguments: ["list"], environment: ["HEKA_FORMAT": "xml"])
            try CoreTests.require(badFormat.status == 1 && badFormat.output.contains("Unknown format"), "The client forwards HEKA_FORMAT (\(shell))")
            let noInput = try execute(shell, script: script, mailbox: mailbox, arguments: ["terminal", "create", "--", "--stdin"], input: "ignored")
            let child = try message(of: noInput)[1]
            try CoreTests.require(child == "--stdin", "--stdin after -- doesn't read the standard input")

            let failing = try execute(shell, script: script, mailbox: mailbox, arguments: ["worktree", "delete", "--worktree", UUID().uuidString, "--force"])
            try CoreTests.require(failing.status == 1, "A reply with ok: false exits 1")
        }
        responder.stop()
        Thread.sleep(forTimeInterval: 0.1)
        let leftovers = (try fm.contentsOfDirectory(atPath: mailbox.path)).filter { $0 != "bin" }
        try CoreTests.require(leftovers.isEmpty, "The client removes its files: \(leftovers)")

        let silent = try execute("/bin/sh", script: script, mailbox: mailbox, arguments: ["list"], environment: ["HEKA_CLIENT_ACCEPT_TIMEOUT": "1"])
        try CoreTests.require(silent.status == 1 && silent.output.contains("isn't responding"), "Without a response, the client gives up")
        let afterSilence = try fm.contentsOfDirectory(atPath: mailbox.path)
        try CoreTests.require(afterSilence == ["bin"], "A client that gives up removes its request")

        let slow = Responder(mailbox: mailbox, acceptsOnly: true)
        slow.start()
        defer { slow.stop() }
        let accepted = try execute("/bin/sh", script: script, mailbox: mailbox, arguments: ["list"])
        slow.stop()
        try CoreTests.require(accepted.status == 1 && accepted.output.contains("didn't respond within 1 seconds"), "An accepted request that never completes times out as announced")
        let afterTimeout = try fm.contentsOfDirectory(atPath: mailbox.path)
        try CoreTests.require(afterTimeout == ["bin"], "A timed out client removes its files")

        let missing = try execute("/bin/sh", script: script, mailbox: root.appendingPathComponent("absent"), arguments: ["list"])
        try CoreTests.require(missing.status == 1 && missing.output.contains("mailbox is missing"), "A missing mailbox is reported")
        print("PASS container client script")
    }
}

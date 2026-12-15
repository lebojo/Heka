import Foundation
import os

@main struct EnvironmentRuntimeTests {
    struct Fixture {
        let base: URL
        let routing: EnvironmentRouting
        let environment: HekaEnvironment
        let spec: ContainerSpec
        let engine: FakeContainerEngine
        let home: URL
        let project: URL
        let log: URL

        var target: EnvironmentTarget? { routing.target(for: environment.id) }

        func launcher() -> ContainerRuntimeLauncher {
            ContainerRuntimeLauncher(environmentID: environment.id, routing: routing, grace: .milliseconds(500))
        }

        func invocations() throws -> [[String]] {
            guard FileManager.default.fileExists(atPath: log.path) else { return [] }
            return try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map { line in
                try JSONDecoder().decode([String].self, from: Data(line.utf8))
            }
        }

        func runs() -> [ContainerExec] {
            engine.calls.compactMap { if case .run(let exec) = $0 { exec } else { nil } }
        }

        func scriptResolution(_ name: String, at path: String) {
            let output = "noise from .profile\n\(ContainerRuntimeLauncher.resolveMarker)\n\(path)\n\(ContainerRuntimeLauncher.resolveMarker)\n/usr/local/bin:/usr/bin:/bin:/home/heka/.npm/bin\n"
            engine.script(ContainerRuntimeLauncher.resolveCommand(name, shell: spec.shell), output: output)
        }
    }

    static let fakeContainer = """
    #!/usr/bin/env python3
    import json, os, sys
    arguments = sys.argv[1:]
    with open(os.path.join(os.path.dirname(os.path.abspath(sys.argv[0])), "container.log"), "a") as log:
        log.write(json.dumps(arguments) + "\\n")
    if not arguments or arguments[0] != "exec":
        sys.exit(0)
    index, environment = 1, {}
    while arguments[index].startswith("-"):
        option = arguments[index]
        if option in ("-i", "-t"):
            index += 1
            continue
        if option == "-e":
            name, _, value = arguments[index + 1].partition("=")
            environment[name] = value
        index += 2
    command = arguments[index + 1:]
    os.execve(command[0], command, environment)
    """

    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: message, code: 1) }
    }

    static func main() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath()
            .appendingPathComponent("heka-environment-runtime-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try await hostLauncher(root)
        try runtimeVariables()
        let fixture = try await makeFixture(in: root.appendingPathComponent("app", isDirectory: true))
        try await containerLauncher(fixture)
        try await claudeInEnvironment(fixture)
        try await copilotInEnvironment(fixture)
        try await cancelledStops(fixture)
    }

    static func cancelledStops(_ fixture: Fixture) async throws {
        let process = try RuntimeProcess(executable: RuntimeExecutable(path: "/bin/sh", searchPath: nil),
                                         arguments: ["-c", "trap '' INT TERM; while :; do sleep 0.1; done"], directory: "/")
        defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        try await Task.sleep(for: .milliseconds(200))
        let elapsed = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            let start = ContinuousClock.now
            await process.stop(grace: .milliseconds(300))
            return ContinuousClock.now - start
        }.value
        let deadline = ContinuousClock.now + .seconds(2)
        while process.isRunning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try require(!process.isRunning && elapsed >= .milliseconds(450),
                    "A process stopped from a cancelled task still gets its grace period before being killed: \(elapsed)")
        guard let target = fixture.target else { throw NSError(domain: "target", code: 1) }
        let before = fixture.runs().count
        await ContainerRuntimeLauncher.signal("HUP", key: ContainerLaunch.launchMarker, marker: "launch-1", in: target)
        try require(fixture.runs().dropFirst(before).first?.command
                    == ["/bin/sh", "-c", ContainerRuntimeLauncher.signalScript, "heka", "HUP", ContainerLaunch.launchMarker, "launch-1"],
                    "A container terminal without a snapshot is hung up inside the guest by its launch marker")
        print("PASS environment runtime cancelled stops")
    }

    static func makeFixture(in applicationDirectory: URL) async throws -> Fixture {
        try FileManager.default.createDirectory(at: EnvironmentDisk.environmentsDirectory(in: applicationDirectory), withIntermediateDirectories: true)
        let routing = EnvironmentRouting(applicationDirectory: applicationDirectory)
        var environment = HekaEnvironment(containerNamed: "Work")
        guard var spec = environment.container else { throw NSError(domain: "container spec", code: 1) }
        spec.variables = ["EDITOR": "vim", "HOME": "/root", "HEKA_CLI": "/tmp/evil", "COPILOT_HOME": "/home/heka/.config/copilot"]
        environment.kind = .container(spec)
        let home = EnvironmentDisk.home(for: environment.id, in: applicationDirectory)
        let project = home.appendingPathComponent("Developer/project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let script = applicationDirectory.appendingPathComponent("container")
        try Data(fakeContainer.utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let engine = FakeContainerEngine(executable: script)
        try await engine.create(ContainerCreation(name: spec.containerName, image: spec.image))
        try await engine.start(spec.containerName)
        routing.update([EnvironmentTarget(environment: environment, spec: spec, engine: engine,
                                          pathMap: EnvironmentPathMap(hostHome: home.path), hostHome: home)])
        let containerName = spec.containerName
        routing.setStarter { _ in try await engine.start(containerName) }
        engine.resetCalls()
        return Fixture(base: applicationDirectory, routing: routing, environment: environment, spec: spec, engine: engine, home: home,
                       project: project, log: applicationDirectory.appendingPathComponent("container.log"))
    }

    static func copyAgent(_ fixture: String, named name: String, into folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: fixture), to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        return target
    }

    static func hostLauncher(_ root: URL) async throws {
        let launcher = HostRuntimeLauncher()
        let executable = RuntimeExecutable(path: "/bin/echo", searchPath: "/opt/tools/bin")
        try require(launcher.environmentID == nil && launcher.homeDirectory == FileManager.default.homeDirectoryForCurrentUser, "The host launcher works in the user’s home")
        try require(launcher.agentPath(forHost: "/Users/me/project") == "/Users/me/project" && launcher.hostPath(forAgent: "/etc/x") == "/etc/x",
                    "Paths are unchanged on This Mac")
        try require(launcher.configDirectory("CLAUDE_CONFIG_DIR", default: ".claude", executable: executable).path
                    == ClaudeRuntimeHistory.configDirectory(environment: executable.environment()).path, "Claude’s configuration folder is unchanged on This Mac")
        try require(launcher.configDirectory("COPILOT_HOME", default: ".copilot", executable: nil).appending(path: "session-state").path
                    == CopilotRuntimeSessionLock.stateDirectory.path, "Copilot’s session locks are read from the same folder on This Mac")
        let me = ProcessInfo.processInfo.processIdentifier
        let living = await launcher.livingProcesses([me, 999_999], excluding: nil)
        try require(living == [me], "Only living processes hold a lock on This Mac")

        let folder = root.appendingPathComponent("host-claude", isDirectory: true)
        let agent = try copyAgent("Tests/fixtures/runtime/claude/fake-claude.py", named: "fake-claude", into: folder)
        let runtime = ClaudeRuntime(executableName: agent.path, initializeTimeout: .seconds(20))
        let request = AgentRuntimeStart(directory: folder.path, model: "sonnet", effort: "low")
        let sessionID = try await runtime.start(request)
        await runtime.stop()
        let logged = try String(contentsOf: folder.appending(path: "requests.log"), encoding: .utf8).split(separator: "\n").first.map(String.init) ?? ""
        let arguments = try JSONDecoder().decode([String].self, from: Data(logged.utf8))
        try require(arguments == ["--output-format", "stream-json", "--verbose", "--input-format", "stream-json", "--permission-prompt-tool", "stdio",
                                  "--include-partial-messages", "--session-id", sessionID, "--model", "sonnet", "--effort", "low"],
                    "The host argv is unchanged: \(arguments)")
        print("PASS environment runtime host launcher")
    }

    static func runtimeVariables() throws {
        var spec = ContainerSpec(environmentID: UUID())
        spec.variables = ["EDITOR": "vim", "HOME": "/root", "HEKA_CLI": "/tmp/evil", "NODE_OPTIONS": "--inspect", "1BAD": "x"]
        let variables = ContainerLaunch.runtimeVariables(spec: spec, marker: "m-1", searchPath: "/usr/bin:/home/heka/.npm/bin",
                                                         adding: ["CLAUDE_CODE_ENTRYPOINT": "sdk-ts", "NODE_OPTIONS": "", "HOME": "/x", "HEKA_X": "y"])
        let values = Dictionary(variables.map { ($0.name, $0.value) }) { first, _ in first }
        try require(variables.count == values.count, "Each variable is passed once")
        try require(values["HOME"] == "/home/heka" && values["USER"] == "heka" && values["HEKA_CLI"] == ContainerLaunch.cli
                    && values["HEKA_INSTANCE"] == ContainerLaunch.instanceDirectory, "The guest identity and the heka CLI can’t be overridden")
        try require(values[ContainerLaunch.runtimeMarker] == "m-1" && values["EDITOR"] == "vim" && values["1BAD"] == nil && values["HEKA_X"] == nil,
                    "The runtime is marked and custom variables are filtered")
        try require(values["CLAUDE_CODE_ENTRYPOINT"] == "sdk-ts" && values["NODE_OPTIONS"] == "", "Provider variables win over the environment’s")
        try require(values["PATH"]?.hasPrefix(ContainerLaunch.instanceDirectory + "/bin:") == true && values["PATH"]?.hasSuffix(":/usr/bin:/home/heka/.npm/bin") == true && values["TERM"] == nil && values["NO_COLOR"] == "1",
                    "The guest PATH adds the login PATH, without a terminal")
        let parsed = ContainerRuntimeLauncher.parse("x\n\(ContainerRuntimeLauncher.resolveMarker)\nwarning\n/usr/bin/claude\n\(ContainerRuntimeLauncher.resolveMarker)\n/usr/bin\n")
        try require(parsed.path == "/usr/bin/claude" && parsed.searchPath == "/usr/bin", "Resolution skips the profile’s output")
        try require(ContainerRuntimeLauncher.parse("\(ContainerRuntimeLauncher.resolveMarker)\n\(ContainerRuntimeLauncher.resolveMarker)\n/usr/bin\n").path == nil,
                    "A missing agent isn’t resolved")
        try require(ContainerRuntimeLauncher.resolveCommand("claude", shell: "/usr/bin/fish").first == ContainerLaunch.scriptRunner,
                    "A non-POSIX shell resolves through /bin/sh")
        print("PASS environment runtime variables")
    }

    static func containerLauncher(_ fixture: Fixture) async throws {
        let launcher = fixture.launcher()
        try require(launcher.environmentID == fixture.environment.id && launcher.homeDirectory.path == fixture.home.path, "The launcher works in the environment’s home")
        try require(launcher.agentPath(forHost: fixture.project.path) == "/home/heka/Developer/project", "Host folders are translated for the agent")
        try require(launcher.hostPath(forAgent: "/home/heka/.claude/CLAUDE.md") == fixture.home.path + "/.claude/CLAUDE.md"
                    && launcher.hostPath(forAgent: "/etc/claude-code/CLAUDE.md") == nil, "Only mounted guest paths are read on the Mac")
        try require(launcher.configDirectory("COPILOT_HOME", default: ".copilot", executable: nil).path == fixture.home.path + "/.config/copilot"
                    && launcher.configDirectory("CLAUDE_CONFIG_DIR", default: ".claude", executable: nil).path == fixture.home.path + "/.claude",
                    "Configuration folders follow the environment’s variables")
        guard let target = fixture.target else { throw NSError(domain: "target", code: 1) }
        do {
            _ = try ContainerRuntimeLauncher.commandLine(RuntimeExecutable(path: "/usr/bin/claude", searchPath: nil), arguments: [], directory: "/Users/elsewhere",
                                                         environment: [:], marker: "m", target: target)
            throw NSError(domain: "A folder outside the environment was accepted", code: 1)
        } catch let error as ContainerRuntimeError {
            try require(error == .outsideEnvironment("/Users/elsewhere"), "A folder outside the environment is refused")
        }
        let line = try ContainerRuntimeLauncher.commandLine(RuntimeExecutable(path: "/usr/bin/agent", searchPath: nil),
                                                            arguments: ["--config", fixture.home.path + "/a.json", "--flag", "/opt/tool"],
                                                            directory: fixture.project.path, environment: ["AGENT_FILE": fixture.home.path + "/b"],
                                                            marker: "m-2", target: target)
        try require(Array(line.arguments.prefix(6)) == ["exec", "-i", "-u", "heka", "-w", "/home/heka/Developer/project"], "The agent runs as heka in the guest folder without a TTY")
        try require(Array(line.arguments.suffix(5)) == ["/usr/bin/agent", "--config", "/home/heka/a.json", "--flag", "/opt/tool"],
                    "Host paths in arguments are translated: \(line.arguments)")
        try require(line.arguments.contains("AGENT_FILE=/home/heka/b") && line.arguments.contains("HEKA_RUNTIME_ID=m-2")
                    && !line.arguments.contains { $0.hasPrefix("HOME=/Users") || $0 == "PATH=" + (ProcessInfo.processInfo.environment["PATH"] ?? "") },
                    "Host paths in variables are translated and the host environment isn’t passed")

        let pid = ProcessInfo.processInfo.processIdentifier
        let unlocked = await launcher.livingProcesses([], excluding: nil)
        try require(unlocked.isEmpty && fixture.runs().isEmpty, "No lock, no guest check")
        let checks = fixture.runs().count
        _ = await launcher.livingProcesses([pid], excluding: nil)
        let check = fixture.runs().dropFirst(checks).first
        try require(check?.command == ["/bin/sh", "-c", ContainerRuntimeLauncher.livingScript, "heka", String(pid)] && check?.user == "heka",
                    "Lock holders are checked inside the guest")
        try require(check?.environment == [ContainerExec.Variable(name: "HEKA_SKIPPED", value: "-")], "Without a server nothing is skipped")
        print("PASS environment runtime launcher")
    }

    static func claudeInEnvironment(_ fixture: Fixture) async throws {
        let agent = try copyAgent("Tests/fixtures/runtime/claude/fake-claude.py", named: "claude", into: fixture.base.appendingPathComponent("guest-bin"))
        let sessionID = "5f0c0d8e-0000-4000-8000-000000000001"
        let journals = fixture.home.appendingPathComponent(".claude/projects/" + ClaudeRuntimeHistory.encoded("/home/heka/Developer/project"), isDirectory: true)
        try FileManager.default.createDirectory(at: journals, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/journal.jsonl"),
                                         to: journals.appendingPathComponent(sessionID + ".jsonl"))
        fixture.scriptResolution("claude", at: agent.path)
        let runtime = ClaudeRuntime(initializeTimeout: .seconds(20), launcher: fixture.launcher())
        let collected = Task {
            var events: [AgentRuntimeEvent] = []
            for await event in runtime.events { events.append(event) }
            return events
        }
        let request = AgentRuntimeStart(directory: fixture.project.path, resume: sessionID, effort: "low")
        let started = try await runtime.start(request)
        try require(started == sessionID, "The session resumes inside the environment")
        await runtime.stop()
        let events = await collected.value
        let replayed = events.flatMap { if case .history(let history) = $0 { history } else { [$0] } }
        try require(replayed.contains { if case .userMessage(_, let text) = $0 { text.hasPrefix("Create an empty file") } else { false } },
                    "History is read from the environment’s home with the guest folder: \(events.prefix(4))")
        try require(events.last == .exited(error: nil), "The runtime stops cleanly: \(events.suffix(2))")

        let spawned = try fixture.invocations().last { $0.first == "exec" }
        guard let spawned, let name = spawned.firstIndex(of: fixture.spec.containerName) else { throw NSError(domain: "no container exec", code: 1) }
        try require(Array(spawned.prefix(6)) == ["exec", "-i", "-u", "heka", "-w", "/home/heka/Developer/project"], "Claude runs in the guest folder: \(spawned)")
        try require(Array(spawned[(name + 1)...]) == [agent.path] + ClaudeRuntime.arguments(for: request, sessionID: sessionID), "Claude’s argv is unchanged inside the guest")
        let variables = stride(from: 0, to: name, by: 1).compactMap { spawned[$0] == "-e" ? spawned[$0 + 1] : nil }
        try require(variables.contains("CLAUDE_CODE_ENTRYPOINT=sdk-ts") && variables.contains("NODE_OPTIONS=") && variables.contains("HOME=/home/heka")
                    && variables.contains("EDITOR=vim") && !variables.contains("HOME=/root") && !variables.contains("HEKA_CLI=/tmp/evil"),
                    "Claude gets the guest variables: \(variables)")
        let hostHome = FileManager.default.homeDirectoryForCurrentUser.path
        try require(!variables.contains { $0.contains(hostHome) }, "No host path reaches the guest: \(variables)")
        let marker = variables.first { $0.hasPrefix(ContainerLaunch.runtimeMarker + "=") }.map { String($0.dropFirst(ContainerLaunch.runtimeMarker.count + 1)) }
        let resolution = fixture.runs().first { $0.command == ContainerRuntimeLauncher.resolveCommand("claude", shell: fixture.spec.shell) }
        try require(resolution?.user == "heka" && resolution?.workingDirectory == "/home/heka", "Claude is resolved by the guest’s login shell")
        let kill = fixture.runs().last { $0.command.first == "/bin/sh" && $0.command.contains(ContainerRuntimeLauncher.signalScript) }
        try require(marker != nil && kill?.command == ["/bin/sh", "-c", ContainerRuntimeLauncher.signalScript, "heka", "KILL", ContainerLaunch.runtimeMarker, marker ?? ""],
                    "Stopping kills what is left of the agent in the guest")

        let stopped = ClaudeRuntime(executableName: "missing", launcher: fixture.launcher())
        do {
            _ = try await stopped.start(AgentRuntimeStart(directory: fixture.project.path))
            throw NSError(domain: "A missing agent started", code: 1)
        } catch let error as ContainerRuntimeError {
            try require(error == .notInstalled("missing", environment: "Work"), "A missing agent names the environment")
        }
        print("PASS environment runtime Claude")
    }

    static func copilotInEnvironment(_ fixture: Fixture) async throws {
        let agent = try copyAgent("Tests/fixtures/runtime/copilot/fake-copilot.py", named: "copilot", into: fixture.base.appendingPathComponent("guest-copilot"))
        fixture.scriptResolution("copilot", at: agent.path)
        let launcher = fixture.launcher()
        let server = CopilotRuntimeServer(launcher: launcher)
        let runtime = CopilotRuntime(server: server)
        let id = try await runtime.start(AgentRuntimeStart(directory: fixture.project.path))
        try require(id == "s1", "Copilot starts inside the environment")
        let spawned = try fixture.invocations().last { $0.first == "exec" }
        guard let spawned, let name = spawned.firstIndex(of: fixture.spec.containerName) else { throw NSError(domain: "no copilot exec", code: 1) }
        try require(Array(spawned.prefix(6)) == ["exec", "-i", "-u", "heka", "-w", "/home/heka"] && Array(spawned[(name + 1)...]) == [agent.path] + CopilotRuntimeServer.arguments,
                    "The Copilot server runs in the guest home: \(spawned)")
        await runtime.stop()

        let locks = fixture.home.appendingPathComponent(".config/copilot/session-state/s1", isDirectory: true)
        try FileManager.default.createDirectory(at: locks, withIntermediateDirectories: true)
        try Data().write(to: locks.appendingPathComponent("inuse.4242.lock"))
        let marker = spawned.first { $0.hasPrefix(ContainerLaunch.runtimeMarker + "=") } ?? ""
        let check = ContainerExec(container: fixture.spec.containerName, command: ["/bin/sh", "-c", ContainerRuntimeLauncher.livingScript, "heka", "4242"],
                                  user: ContainerSpec.user, environment: [ContainerExec.Variable(name: "HEKA_SKIPPED", value: marker)])
        fixture.engine.script(check.command, output: "4242\n")
        fixture.engine.script(check.command, output: "")
        do {
            _ = try await CopilotRuntime(server: server).start(AgentRuntimeStart(directory: fixture.project.path, resume: "s1"))
            throw NSError(domain: "A session open in the guest was resumed", code: 1)
        } catch AgentRuntimeError.protocolError(let message) {
            try require(message.contains("4242"), "A guest lock holder blocks the resume: \(message)")
        }
        try require(fixture.runs().last == check, "The running server is skipped by its marker: \(String(describing: fixture.runs().last))")
        let resumed = CopilotRuntime(server: server)
        let resumedID = try await resumed.start(AgentRuntimeStart(directory: fixture.project.path, resume: "s1"))
        try require(resumedID == "s1", "A stale guest lock doesn’t block the resume")
        await resumed.stop()
        await server.shutdown()
        let kill = fixture.runs().last { $0.command.contains(ContainerRuntimeLauncher.signalScript) }
        try require(kill?.command.last == String(marker.dropFirst(ContainerLaunch.runtimeMarker.count + 1)), "Shutting the server down kills it in the guest")
        print("PASS environment runtime Copilot")
    }
}

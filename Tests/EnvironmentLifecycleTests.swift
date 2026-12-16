import Foundation
import os

private final class TrashLog: Sendable {
    private let items = OSAllocatedUnfairLock<[URL]>(initialState: [])
    private let failing = OSAllocatedUnfairLock(initialState: false)
    func append(_ url: URL) { items.withLock { $0.append(url) } }
    var value: [URL] { items.withLock { $0 } }
    var fails: Bool {
        get { failing.withLock { $0 } }
        set { failing.withLock { $0 = newValue } }
    }
}

private final class GatedEngine: ContainerEngine {
    let base: FakeContainerEngine
    private let state = OSAllocatedUnfairLock(initialState: (held: Set<FakeContainerEngine.Operation>(), entered: Set<FakeContainerEngine.Operation>()))

    init(base: FakeContainerEngine) { self.base = base }

    var executable: URL { base.executable }

    func hold(_ operation: FakeContainerEngine.Operation) { state.withLock { _ = $0.held.insert(operation) } }

    func release(_ operation: FakeContainerEngine.Operation) { state.withLock { _ = $0.held.remove(operation) } }

    func hasEntered(_ operation: FakeContainerEngine.Operation) -> Bool { state.withLock { $0.entered.contains(operation) } }

    func waitUntilEntered(_ operation: FakeContainerEngine.Operation) async {
        while !hasEntered(operation) { try? await Task.sleep(for: .milliseconds(10)) }
    }

    private func pass(_ operation: FakeContainerEngine.Operation) async {
        state.withLock { _ = $0.entered.insert(operation) }
        while state.withLock({ $0.held.contains(operation) }) { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func version() async throws -> ContainerVersion { try await base.version() }
    func serviceStatus() async throws -> ContainerServiceStatus { try await base.serviceStatus() }
    func list() async throws -> [ContainerSummary] { try await base.list() }
    func inspect(_ name: String) async throws -> ContainerSummary? { try await base.inspect(name) }
    func imageExists(_ reference: String) async throws -> Bool { try await base.imageExists(reference) }
    func pull(_ reference: String, progress: @escaping @Sendable (String) -> Void) async throws { try await base.pull(reference, progress: progress) }
    func create(_ creation: ContainerCreation) async throws { try await base.create(creation) }
    func start(_ name: String) async throws { try await base.start(name) }

    func stop(_ name: String, timeout: TimeInterval) async throws {
        await pass(.stop)
        try await base.stop(name, timeout: timeout)
    }

    func delete(_ name: String, force: Bool) async throws {
        await pass(.delete)
        try await base.delete(name, force: force)
    }

    func run(_ exec: ContainerExec, timeout: TimeInterval) async throws -> Data { try await base.run(exec, timeout: timeout) }
    func createNetwork(_ name: String) async throws { try await base.createNetwork(name) }
    func deleteNetwork(_ name: String) async throws { try await base.deleteNetwork(name) }
}

struct ShellResult {
    let status: Int32
    let output: String
    let error: String
}

@main struct EnvironmentLifecycleTests {
    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    static func throwsError(_ operation: () async throws -> Void) async -> Error? {
        do {
            try await operation()
            return nil
        } catch { return error }
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: WorkspacePath.canonical(fm.temporaryDirectory))
            .appendingPathComponent("heka-environment-lifecycle-tests-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try mounts(in: root.appendingPathComponent("mounts", isDirectory: true))
        try bootstrapScript(in: root.appendingPathComponent("bootstrap", isDirectory: true))
        try await inventory(in: root.appendingPathComponent("inventory", isDirectory: true))
        try await lifecycle(in: root.appendingPathComponent("lifecycle", isDirectory: true))
        try await availability(in: root.appendingPathComponent("availability", isDirectory: true))
        try await specAndVolumes(in: root.appendingPathComponent("volumes", isDirectory: true))
        try await busyEnvironments(in: root.appendingPathComponent("busy", isDirectory: true))
        try await launchAvailability(in: root.appendingPathComponent("launch", isDirectory: true))
        try template(in: root.appendingPathComponent("template", isDirectory: true))
        try await sshEnvironments(in: root.appendingPathComponent("ssh", isDirectory: true))
    }

    @MainActor static func sshEnvironments(in directory: URL) async throws {
        let suite = "heka-ssh-lifecycle-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EnvironmentStore(fileURL: EnvironmentDisk.fileURL(in: directory), defaults: defaults)
        let runner = FakeSSHRunner { _ in result(0, goodProbe) }
        let trash = TrashLog()
        let targets = SSHTargets()
        let controller = EnvironmentController(store: store, engineFactory: { _ in FakeContainerEngine() }, facts: { facts(executable: nil) },
                                               routing: EnvironmentRouting(applicationDirectory: directory),
                                               ssh: SSHConnections(runner: runner, targets: targets, controlDirectory: { directory.path }),
                                               applicationDirectory: directory, trashItem: { url in trash.append(url) })
        let box = try controller.addSSH(name: " Box ", symbol: .server, destination: " me@box ", port: 2200)
        try require(box.name == "Box" && box.ssh == SSHSpec(destination: "me@box", port: 2200) && store.state(of: box.id) == .stopped
                    && FileManager.default.fileExists(atPath: EnvironmentDisk.home(for: box.id, in: directory).path),
                    "An SSH host is saved trimmed, disconnected, with a placeholder home")
        try require(targets.isSSH(box.id) && controller.sshEnvironment(box.id) == box, "The host is registered for routing")
        let duplicate = await throwsError { try controller.addSSH(name: "box", destination: "other") }
        try require(duplicate != nil, "Names stay unique across kinds")
        let invalid = await throwsError { try controller.addSSH(name: "Bad", destination: "-oProxyCommand=x") }
        try require(invalid?.localizedDescription.contains("-") == true && store.environments.count == 1, "An option can’t be saved as a host")
        try await controller.start(box.id)
        try require(store.state(of: box.id) == .running && targets.target(for: box.id)?.facts.home == "/home/dev", "Starting connects and publishes the running state")
        try await controller.ensureRunning(box.id)
        try require(runner.calls.filter { $0.remoteCommand == SSHProbe.command }.count == 1, "A connected host isn’t probed again")
        var edited = box
        edited.kind = .ssh(SSHSpec(destination: "me@other"))
        try controller.update(edited)
        try await Task.sleep(for: .milliseconds(100))
        try require(store.state(of: box.id) == .stopped, "Changing the address disconnects the host")
        try await controller.stop(box.id)
        try require(store.state(of: box.id) == .stopped, "Stopping disconnects")
        let report = await controller.deletionReport(for: box.id)
        try require(report.remoteSessionsError != nil, "A disconnected host can’t list its sessions and says so")
        try await controller.start(box.id)
        try await controller.delete(box.id, keepHome: true)
        try require(store.environment(box.id) == nil && !targets.isSSH(box.id) && trash.value.count == 1, "Deleting forgets the host and trashes its placeholder")
        print("PASS ssh environments")
    }

    static func mounts(in directory: URL) throws {
        let work = HekaEnvironment(containerNamed: "Work")
        let school = HekaEnvironment(containerNamed: "School")
        let docs = SharedVolume(name: "docs", hostPath: "/Users/me/Docs", access: [work.id: .readOnly])
        let assets = SharedVolume(name: "assets", hostPath: "/Users/me/Assets/", access: [work.id: .readWrite, school.id: .readOnly])
        let hidden = SharedVolume(name: "private", hostPath: "/Users/me/Private", access: [school.id: .readWrite])
        let invalid = SharedVolume(name: "a/b", hostPath: "/Users/me/Bad", access: [work.id: .readWrite])
        let mounts = try EnvironmentMounts.mounts(for: work, sharedVolumes: [docs, hidden, assets, invalid], applicationDirectory: directory)
        let home = EnvironmentDisk.home(for: work.id, in: directory).standardizedFileURL.path
        let mailbox = EnvironmentDisk.mailbox(for: work.id, in: directory).standardizedFileURL.path
        try require(mounts == [ContainerMount(source: home, target: "/home/heka"), ContainerMount(source: mailbox, target: "/opt/heka"),
                               ContainerMount(source: "/Users/me/Assets", target: "/shared/assets"),
                               ContainerMount(source: "/Users/me/Docs", target: "/shared/docs", readOnly: true)],
                    "Home and mailbox come first, then the environment's valid volumes sorted by name, read-only when asked")
        let reordered = try EnvironmentMounts.mounts(for: work, sharedVolumes: [assets, docs], applicationDirectory: directory)
        try require(EnvironmentMounts.fingerprint(mounts) == EnvironmentMounts.fingerprint(reordered.reversed())
                    && EnvironmentMounts.fingerprint(mounts).hasPrefix("v1-"), "The fingerprint doesn't depend on order")
        var writable = docs
        writable.access[work.id] = .readWrite
        let changed = try EnvironmentMounts.mounts(for: work, sharedVolumes: [assets, writable], applicationDirectory: directory)
        try require(EnvironmentMounts.fingerprint(changed) != EnvironmentMounts.fingerprint(mounts), "Changing access changes the fingerprint")
        let bare = try EnvironmentMounts.mounts(for: work, sharedVolumes: [], applicationDirectory: directory)
        try require(EnvironmentMounts.fingerprint(bare) != EnvironmentMounts.fingerprint(mounts), "Removing a volume changes the fingerprint")
        let labels = EnvironmentMounts.labels(for: work, mounts: bare)
        try require(labels == ["heka.environment": work.id.uuidString, "heka.mounts": EnvironmentMounts.fingerprint(bare),
                               "heka.spec": EnvironmentMounts.specFingerprint(work.container ?? ContainerSpec(environmentID: work.id))],
                    "Labels carry the id and both fingerprints")
        let refusedHost: Bool
        do {
            _ = try EnvironmentMounts.mounts(for: .main, sharedVolumes: [], applicationDirectory: directory)
            refusedHost = false
        } catch { refusedHost = true }
        try require(refusedHost, "This Mac has no mounts")
        let comma = SharedVolume(name: "comma", hostPath: "/Users/me/a,b", access: [work.id: .readWrite])
        let refusedComma: Bool
        do {
            _ = try EnvironmentMounts.mounts(for: work, sharedVolumes: [comma], applicationDirectory: directory)
            refusedComma = false
        } catch ContainerEngineError.invalidArgument { refusedComma = true }
        catch { refusedComma = false }
        try require(refusedComma, "A comma in a mounted path is refused")
        print("PASS environment mounts and fingerprint")
    }

    static func shell(_ shell: String, _ arguments: [String], environment: [String: String] = [:]) throws -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        let output = Pipe(), error = Pipe()
        process.standardOutput = output
        process.standardError = error
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = error.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return ShellResult(status: process.terminationStatus, output: String(decoding: outputData, as: UTF8.self),
                           error: String(decoding: errorData, as: UTF8.self))
    }

    static func bootstrapScript(in directory: URL) throws {
        let fm = FileManager.default
        let shells = ["/bin/sh", "/bin/dash", "/bin/bash"].filter { fm.isExecutableFile(atPath: $0) }
        for path in shells {
            let check = try shell(path, ["-n", "-c", EnvironmentBootstrap.script])
            try require(check.status == 0, "The bootstrap script parses with \(path): \(check.error)")
        }

        let exec = EnvironmentBootstrap.exec(container: "heka-env-1234abcd", uid: 501, gid: 20)
        try require(try ContainerArguments.exec(exec) == ["exec", "-u", "root", "heka-env-1234abcd", "/bin/sh", "-c", EnvironmentBootstrap.script,
                                                          "heka-bootstrap", "501", "20", String(EnvironmentBootstrap.version)],
                    "The bootstrap runs as root with the script as one argument and uid, gid and version as positional parameters")
        try require(try ContainerArguments.exec(EnvironmentBootstrap.markerExec(container: "heka-env-1234abcd"))
                    == ["exec", "-u", "root", "heka-env-1234abcd", "/bin/sh", "-c", "cat /etc/heka-bootstrap 2>/dev/null; exit 0"],
                    "The marker is read as root without failing when it's missing")
        try require(EnvironmentBootstrap.needsBootstrap(marker: Data()) && EnvironmentBootstrap.needsBootstrap(marker: Data("0\n".utf8))
                    && !EnvironmentBootstrap.needsBootstrap(marker: Data("\(EnvironmentBootstrap.version)\n".utf8))
                    && !EnvironmentBootstrap.needsBootstrap(marker: Data("\(EnvironmentBootstrap.version + 1)".utf8))
                    && EnvironmentBootstrap.needsBootstrap(marker: Data("garbage".utf8)), "A missing or older marker asks for a bootstrap")

        let uid = String(getuid()), gid = String(getgid())
        for (index, path) in shells.enumerated() {
            let system = directory.appendingPathComponent("root-\(index)", isDirectory: true)
            let etc = system.appendingPathComponent("etc", isDirectory: true)
            try fm.createDirectory(at: etc, withIntermediateDirectories: true)
            try Data("root:x:0:0:root:/root:/bin/sh\nother:x:\(uid):100:Other:/home/other:/bin/sh".utf8).write(to: etc.appendingPathComponent("passwd"))
            try Data("root:x:0:\ndialout:x:\(gid):\n".utf8).write(to: etc.appendingPathComponent("group"))
            try Data("root:*:19000:0:99999:7:::\n".utf8).write(to: etc.appendingPathComponent("shadow"))
            let arguments = ["-c", EnvironmentBootstrap.script, "heka-bootstrap", uid, gid, String(EnvironmentBootstrap.version)]
            let first = try shell(path, arguments, environment: ["HEKA_BOOTSTRAP_ROOT": system.path])
            try require(first.status == 0, "The bootstrap succeeds with \(path): \(first.error)")
            let second = try shell(path, arguments, environment: ["HEKA_BOOTSTRAP_ROOT": system.path])
            try require(second.status == 0, "Running the bootstrap again succeeds with \(path): \(second.error)")
            let passwd = try String(contentsOf: etc.appendingPathComponent("passwd"), encoding: .utf8)
            let group = try String(contentsOf: etc.appendingPathComponent("group"), encoding: .utf8)
            let shadow = try String(contentsOf: etc.appendingPathComponent("shadow"), encoding: .utf8)
            let hekaLines = passwd.split(separator: "\n").filter { $0.hasPrefix("heka:") }
            try require(hekaLines.count == 1 && hekaLines[0].hasPrefix("heka:x:\(uid):\(gid):Heka:/home/heka:"),
                        "The heka user is added once with the Mac's uid and gid, even when another user has the same uid")
            try require(passwd.contains("other:x:\(uid):100:Other:/home/other:/bin/sh\n"), "Existing users are kept")
            try require(group == "root:x:0:\ndialout:x:\(gid):\n", "An existing group with the same gid is reused")
            try require(shadow.split(separator: "\n").filter { $0.hasPrefix("heka:") }.count == 1, "The shadow entry is added once")
            let profile = try String(contentsOf: etc.appendingPathComponent("profile.d/heka.sh"), encoding: .utf8)
            try require(profile.contains("/opt/heka/bin:/home/heka/.local/bin:$PATH") && profile.contains("NPM_CONFIG_PREFIX=/home/heka/.local"),
                        "The profile puts Heka's tools first and installs npm packages in the home folder")
            let gitconfig = system.appendingPathComponent("home/heka/.gitconfig")
            let safe = try shell("/usr/bin/git", ["config", "--file", gitconfig.path, "--get-all", "safe.directory"])
            try require(safe.output == "*\n", "safe.directory is set once")
            try require(try String(contentsOf: etc.appendingPathComponent("heka-bootstrap"), encoding: .utf8) == "\(EnvironmentBootstrap.version)\n",
                        "The marker holds the version")
        }

        let custom = directory.appendingPathComponent("custom", isDirectory: true)
        try fm.createDirectory(at: custom.appendingPathComponent("etc", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: custom.appendingPathComponent("home/heka", isDirectory: true), withIntermediateDirectories: true)
        try Data("root:x:0:0:root:/root:/bin/sh\nheka:x:1000:1000::/home/heka:/bin/sh\n".utf8).write(to: custom.appendingPathComponent("etc/passwd"))
        try Data("root:x:0:\nheka:x:1000:\n".utf8).write(to: custom.appendingPathComponent("etc/group"))
        try Data("[safe]\n\tdirectory = /home/heka/Developer/repo\n".utf8).write(to: custom.appendingPathComponent("home/heka/.gitconfig"))
        let unusedGID = "4242"
        let customRun = try shell("/bin/sh", ["-c", EnvironmentBootstrap.script, "heka-bootstrap", uid, unusedGID, "1"],
                                  environment: ["HEKA_BOOTSTRAP_ROOT": custom.path])
        try require(customRun.status == 0, "The bootstrap adapts an image that already has a heka user: \(customRun.error)")
        let customPasswd = try String(contentsOf: custom.appendingPathComponent("etc/passwd"), encoding: .utf8)
        let customGroup = try String(contentsOf: custom.appendingPathComponent("etc/group"), encoding: .utf8)
        let customHeka = customPasswd.split(separator: "\n").filter { $0.hasPrefix("heka:") }
        try require(customHeka.count == 1 && customHeka[0].hasPrefix("heka:x:\(uid):\(unusedGID):Heka:/home/heka:"), "An existing heka user gets the Mac's uid")
        try require(customGroup.contains("heka:x:1000:\n") && customGroup.contains("heka\(unusedGID):x:\(unusedGID):\n"),
                    "A free gid gets its own group when heka is already taken")
        let kept = try shell("/usr/bin/git", ["config", "--file", custom.appendingPathComponent("home/heka/.gitconfig").path, "--get-all", "safe.directory"])
        try require(kept.output == "/home/heka/Developer/repo\n", "An existing safe.directory is left alone")

        let planted = directory.appendingPathComponent("planted", isDirectory: true)
        let outside = directory.appendingPathComponent("outside-config")
        try fm.createDirectory(at: planted.appendingPathComponent("etc", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: planted.appendingPathComponent("home/heka", isDirectory: true), withIntermediateDirectories: true)
        try Data("root:x:0:0:root:/root:/bin/sh\n".utf8).write(to: planted.appendingPathComponent("etc/passwd"))
        try Data("root:x:0:\n".utf8).write(to: planted.appendingPathComponent("etc/group"))
        try Data("[user]\n\tname = root\n".utf8).write(to: outside)
        let plantedConfig = planted.appendingPathComponent("home/heka/.gitconfig")
        try fm.createSymbolicLink(at: plantedConfig, withDestinationURL: outside)
        let plantedRun = try shell("/bin/sh", ["-c", EnvironmentBootstrap.script, "heka-bootstrap", uid, gid, "1"],
                                   environment: ["HEKA_BOOTSTRAP_ROOT": planted.path])
        try require(plantedRun.status == 0, "The bootstrap replaces a planted .gitconfig link: \(plantedRun.error)")
        let plantedType = try fm.attributesOfItem(atPath: plantedConfig.path)[.type] as? FileAttributeType
        try require(plantedType == .typeRegular && (try String(contentsOf: outside, encoding: .utf8)) == "[user]\n\tname = root\n",
                    "The bootstrap never writes through a .gitconfig link planted by heka")

        let invalid = try shell("/bin/sh", ["-c", EnvironmentBootstrap.script, "heka-bootstrap", "abc", gid, "1"],
                                environment: ["HEKA_BOOTSTRAP_ROOT": custom.path])
        try require(invalid.status != 0 && invalid.error.contains("heka-bootstrap: invalid user ID"), "Invalid arguments fail with a clear message")
        let rootUser = try shell("/bin/sh", ["-c", EnvironmentBootstrap.script, "heka-bootstrap", "0", gid, "1"],
                                 environment: ["HEKA_BOOTSTRAP_ROOT": custom.path])
        try require(rootUser.status != 0 && rootUser.error.contains("can't be root"), "The heka user is never root")
        print("PASS environment bootstrap script")
    }

    static func inventory(in home: URL) async throws {
        let fm = FileManager.default
        let files = [".claude/projects/-home-heka-Developer-repo/one.jsonl", ".claude/projects/-home-heka-Developer-repo/two.jsonl",
                     ".claude/projects/-home-heka/notes.txt", ".codex/sessions/2026/12/05/rollout-2026-12-05-abc.jsonl",
                     ".codex/sessions/2026/12/05/other.jsonl", ".copilot/session-state/first/events.jsonl",
                     ".claude/.credentials.json", ".config/gh/hosts.yml", ".local/bin/claude", ".local/bin/codex",
                     ".local/share/opencode/opencode.db", "Developer/repo/.git/HEAD", "Developer/notes/readme.md"]
        for file in files {
            let url = home.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 65, count: 100).write(to: url)
        }
        let report = await EnvironmentInventory.report(home: home)
        try require(report.conversationCount == 4 && report.hasOpenCodeConversations && report.hasConversations,
                    "Claude, Codex and Copilot conversations are counted and OpenCode history is noticed")
        try require(report.signIns == [.claude, .gitHub, .copilot], "Sign-ins are found by their files")
        try require(report.tools == ["claude", "codex"] && report.projects == ["repo"], "Installed tools and Git projects are listed")
        try require(report.homeSize >= 1_300, "The home folder size is measured")
        let empty = await EnvironmentInventory.report(home: home.appendingPathComponent("missing"))
        try require(empty == EnvironmentDeletionReport(), "A missing home folder reports nothing")
        print("PASS environment deletion inventory")
    }

    static func facts(executable: URL? = URL(fileURLWithPath: "/usr/local/bin/container")) -> SystemFacts {
        SystemFacts(isAppleSilicon: true, osMajorVersion: 26, containerExecutable: executable)
    }

    @MainActor static func lifecycle(in directory: URL) async throws {
        let fm = FileManager.default
        let suite = "heka-environment-lifecycle-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EnvironmentStore(fileURL: EnvironmentDisk.fileURL(in: directory), defaults: defaults)
        let engine = FakeContainerEngine(images: [])
        let routing = EnvironmentRouting(applicationDirectory: directory)
        let trash = TrashLog()
        let trashFolder = directory.appendingPathComponent("Trash", isDirectory: true)
        try fm.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let controller = EnvironmentController(store: store, engineFactory: { _ in engine }, facts: { facts() }, routing: routing,
                                               applicationDirectory: directory,
                                               serviceStarter: { _ in },
                                               trashItem: { url in
                                                   if trash.fails { throw CocoaError(.fileWriteNoPermission) }
                                                   trash.append(url)
                                                   try FileManager.default.moveItem(at: url, to: trashFolder.appendingPathComponent(UUID().uuidString))
                                               })

        await controller.refreshAvailability()
        try require(store.availability == .ready, "The availability is published to the store")
        engine.resetCalls()

        let work = try await controller.create(name: "  Work ", symbol: .briefcase, tint: .blue, cpus: 2, memory: "4G", skipsPermissions: true)
        guard let spec = work.container else { throw WorkspaceError(message: "FAIL: container spec") }
        try require(work.name == "Work" && spec.cpus == 2 && spec.memory == "4G" && spec.skipsPermissions == true && spec.image == ContainerSpec.defaultImage
                    && store.environment(work.id) == work, "Creating saves the trimmed name and the container settings")
        let operations = engine.operations
        try require(operations == [.inspect, .imageExists, .pull, .create, .start, .run, .run],
                    "Creating inspects, pulls the missing image, creates, starts, reads the marker and bootstraps: \(operations)")
        guard case .create(let creation)? = engine.calls.first(where: { $0.operation == .create }) else { throw WorkspaceError(message: "FAIL: no creation") }
        let expectedMounts = try EnvironmentMounts.mounts(for: work, sharedVolumes: [], applicationDirectory: directory)
        try require(creation.name == spec.containerName && creation.image == spec.image && creation.mounts == expectedMounts
                    && creation.cpus == 2 && creation.memory == "4G" && creation.command == ContainerCreation.idleCommand
                    && creation.labels == EnvironmentMounts.labels(for: work, mounts: expectedMounts),
                    "The container mounts the home and mailbox and carries the environment and mount labels")
        guard case .run(let bootstrap)? = engine.calls.last else { throw WorkspaceError(message: "FAIL: no bootstrap") }
        try require(bootstrap == EnvironmentBootstrap.exec(container: spec.containerName), "The bootstrap runs with the Mac's uid and gid")
        try require(store.state(of: work.id) == .running && controller.operations[work.id] == nil && !controller.needsRestart(work.id),
                    "A created environment is running without a pending operation")
        try require(fm.fileExists(atPath: EnvironmentDisk.home(for: work.id, in: directory).appendingPathComponent("Developer").path)
                    && fm.fileExists(atPath: EnvironmentDisk.mailbox(for: work.id, in: directory).path), "The home and mailbox are prepared")
        try require(routing.target(for: work.id)?.containerName == spec.containerName
                    && routing.target(forHostPath: EnvironmentDisk.home(for: work.id, in: directory).appendingPathComponent("Developer/repo").path)?.id == work.id,
                    "Routing targets are published")

        engine.resetCalls()
        try await routing.ensureRunning(work.id)
        try require(engine.operations == [.inspect], "Ensuring a running, bootstrapped environment only inspects it: \(engine.operations)")

        try await engine.stop(spec.containerName, timeout: 0)
        engine.resetCalls()
        async let first: Void = controller.ensureRunning(work.id)
        async let second: Void = controller.ensureRunning(work.id)
        _ = try await (first, second)
        try require(engine.operations == [.inspect, .start], "Concurrent calls start a stopped environment once: \(engine.operations)")

        let marker = home(of: work, in: directory).appendingPathComponent("Developer/kept.txt")
        try Data("kept".utf8).write(to: marker)
        try await engine.delete(spec.containerName, force: true)
        engine.resetCalls()
        try await controller.ensureRunning(work.id)
        try require(engine.operations == [.inspect, .imageExists, .create, .start, .run, .run] && fm.fileExists(atPath: marker.path),
                    "A missing container is created again, bootstrapped again, and the home folder is kept: \(engine.operations)")

        await controller.refreshStates()
        try require(store.state(of: work.id) == .running && !controller.needsRestart(work.id), "Refreshing reads the running state")
        let volumeFolder = directory.deletingLastPathComponent().appendingPathComponent("lifecycle-volume", isDirectory: true)
        try fm.createDirectory(at: volumeFolder, withIntermediateDirectories: true)
        try store.add(SharedVolume(name: "docs", hostPath: volumeFolder.path, access: [work.id: .readOnly]))
        try require(controller.needsRestart(work.id), "A new volume asks for a restart")
        engine.resetCalls()
        try await controller.ensureRunning(work.id)
        try require(engine.operations == [.inspect], "A running container isn't recreated behind the user's back")

        try await controller.restart(work.id)
        try require(engine.operations == [.inspect, .inspect, .stop, .inspect, .delete, .imageExists, .create, .start, .run, .run],
                    "Restarting applies mount changes by recreating the stopped container: \(engine.operations)")
        try require(engine.calls.contains(.delete(spec.containerName, force: false)), "The stopped container is deleted without force")
        try require(engine.container(spec.containerName)?.creation.mounts.last == ContainerMount(source: volumeFolder.standardizedFileURL.path,
                                                                                                    target: "/shared/docs", readOnly: true),
                    "The recreated container mounts the volume read-only")
        try require(!controller.needsRestart(work.id) && store.state(of: work.id) == .running, "The restart is applied")

        try await controller.stop(work.id)
        try require(store.state(of: work.id) == .stopped && engine.container(spec.containerName)?.isRunning == false, "Stopping stops the container")
        try await engine.start(spec.containerName)
        await controller.refreshStates()
        try require(store.state(of: work.id) == .running, "Refreshing notices a container started elsewhere")
        try await engine.stop(spec.containerName, timeout: 0)
        engine.fail(.start)
        let failure = await throwsError { try await controller.start(work.id) }
        try require(failure != nil && controller.operations[work.id]?.error?.contains("Scripted failure") == true
                    && store.state(of: work.id) == .stopped, "A failed start keeps a readable error and the real state")
        engine.succeed(.start)
        try await controller.start(work.id)
        try require(controller.operations[work.id] == nil && store.state(of: work.id) == .running, "Starting again clears the error")

        engine.addImage("docker.io/library/alpine:3.20")
        engine.script(EnvironmentBootstrap.markerCommand, output: "\(EnvironmentBootstrap.version)\n")
        engine.resetCalls()
        let school = try await controller.create(name: "School", image: " docker.io/library/alpine:3.20 ")
        try require(school.container?.image == "docker.io/library/alpine:3.20" && engine.operations == [.inspect, .imageExists, .create, .start, .run],
                    "An image already present isn't pulled and an up-to-date marker skips the bootstrap: \(engine.operations)")
        let duplicate = await throwsError { _ = try await controller.create(name: "school") }
        try require(duplicate != nil && store.environments.count == 2, "Names stay unique")
        let badMemory = await throwsError { _ = try await controller.create(name: "Lab", memory: "lots") }
        try require(badMemory != nil && store.environments.count == 2, "Invalid settings are refused before anything is saved")

        let cancelled = try controller.add(name: "Lab")
        let starting = Task { try await controller.start(cancelled.id) }
        starting.cancel()
        let cancellation = await throwsError { try await starting.value }
        try require(cancellation is CancellationError && store.environment(cancelled.id) != nil
                    && controller.operations[cancelled.id]?.error == EnvironmentLifecycleError.cancelled.localizedDescription,
                    "Stopping a creation keeps the environment listed with its error")
        try await controller.start(cancelled.id)
        try require(store.state(of: cancelled.id) == .running && controller.operations[cancelled.id] == nil, "A cancelled creation can be retried")

        let schoolName = school.container?.containerName ?? ""
        await controller.stopAll(timeout: .seconds(5))
        try require(engine.containers.values.allSatisfy { !$0.isRunning } && store.state(of: work.id) == .stopped,
                    "Quitting stops every running environment")

        let report = await controller.deletionReport(for: work.id)
        try require(report.sharedVolumes == ["docs"] && report.homeSize > 0, "The deletion report lists the volumes that stay")

        try await controller.delete(school.id, keepHome: true)
        try require(engine.container(schoolName) == nil && store.environment(school.id) == nil && routing.target(for: school.id) == nil
                    && fm.fileExists(atPath: EnvironmentDisk.home(for: school.id, in: directory).path) && trash.value.isEmpty,
                    "Deleting the container only keeps the home folder")
        try require(engine.calls.contains(.delete(schoolName, force: true)), "Deleting forces the container down")

        trash.fails = true
        let trashFailure = await throwsError { try await controller.delete(work.id, keepHome: false) }
        try require(trashFailure as? EnvironmentLifecycleError != nil && store.environment(work.id) != nil
                    && controller.operations[work.id]?.error != nil, "An environment whose folder can't be trashed is kept")
        trash.fails = false
        try await controller.delete(work.id, keepHome: false)
        try require(store.environment(work.id) == nil && trash.value == [EnvironmentDisk.root(for: work.id, in: directory)]
                    && !fm.fileExists(atPath: EnvironmentDisk.root(for: work.id, in: directory).path)
                    && store.sharedVolumes.first?.access[work.id] == nil, "Moving an environment to the Trash trashes its folder and revokes its volumes")
        print("PASS environment lifecycle")
    }

    static func home(of environment: HekaEnvironment, in directory: URL) -> URL {
        EnvironmentDisk.home(for: environment.id, in: directory)
    }

    @MainActor static func availability(in directory: URL) async throws {
        let suite = "heka-environment-availability-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EnvironmentStore(fileURL: EnvironmentDisk.fileURL(in: directory), defaults: defaults)
        let work = HekaEnvironment(containerNamed: "Work")
        try store.add(work)

        let missing = EnvironmentController(store: store, engineFactory: { _ in FakeContainerEngine() }, facts: { facts(executable: nil) },
                                            routing: EnvironmentRouting(applicationDirectory: directory), applicationDirectory: directory)
        await missing.refreshAvailability()
        try require(store.availability == .cliMissing && store.state(of: work.id) == .unavailable(EnvironmentAvailability.cliMissing.message),
                    "Without the CLI, environments are unavailable")
        let notReady = await throwsError { try await missing.ensureRunning(work.id) }
        try require(notReady as? EnvironmentLifecycleError == .notReady(EnvironmentAvailability.cliMissing.message), "Starting explains why it can't")
        let unknown = await throwsError { try await missing.ensureRunning(UUID()) }
        try require(unknown is EnvironmentRoutingError, "Unknown environments are refused")
        try await missing.delete(work.id, keepHome: true)
        try require(store.environment(work.id) == nil, "Without the CLI an environment can still be removed")
        try store.add(work)

        let engine = FakeContainerEngine(serviceStatus: .stopped)
        let controller = EnvironmentController(store: store, engineFactory: { _ in engine }, facts: { facts() },
                                               routing: EnvironmentRouting(applicationDirectory: directory), applicationDirectory: directory,
                                               serviceStarter: { _ in engine.setServiceStatus(.running) })
        await controller.refreshAvailability()
        try require(store.availability == .serviceStopped && store.state(of: work.id) == .unavailable(EnvironmentAvailability.serviceStopped.message),
                    "A stopped service is reported")
        let blocked = await throwsError { try await controller.delete(work.id, keepHome: true) }
        try require(blocked != nil && store.environment(work.id) != nil && controller.operations[work.id]?.error != nil,
                    "Deleting waits for the service so the container isn't left behind")
        await controller.startService()
        try require(store.availability == .ready && controller.serviceStart == .idle && store.state(of: work.id) == .missing,
                    "Starting the service makes environments ready and refreshes their state")

        let failing = EnvironmentController(store: store, engineFactory: { _ in engine }, facts: { facts() },
                                            routing: EnvironmentRouting(applicationDirectory: directory), applicationDirectory: directory,
                                            serviceStarter: { _ in throw ReadCommandError(message: "kernel not installed") })
        await failing.startService()
        try require(failing.serviceStart == .failed("kernel not installed"), "A failed service start keeps its message")

        print("PASS environment availability and service start")
    }

    @MainActor static func specAndVolumes(in directory: URL) async throws {
        let fm = FileManager.default
        let suite = "heka-environment-volumes-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let hostHome = directory.deletingLastPathComponent().appendingPathComponent("volumes-home", isDirectory: true)
        try fm.createDirectory(at: hostHome, withIntermediateDirectories: true)
        let store = EnvironmentStore(fileURL: EnvironmentDisk.fileURL(in: directory), defaults: defaults)
        let engine = FakeContainerEngine()
        engine.script(EnvironmentBootstrap.markerCommand, output: "\(EnvironmentBootstrap.version)\n")
        let trash = TrashLog()
        let trashFolder = directory.appendingPathComponent("Trash", isDirectory: true)
        try fm.createDirectory(at: trashFolder, withIntermediateDirectories: true)
        let controller = EnvironmentController(store: store, engineFactory: { _ in engine }, facts: { facts() },
                                               routing: EnvironmentRouting(applicationDirectory: directory), applicationDirectory: directory,
                                               serviceStarter: { _ in },
                                               trashItem: { url in
                                                   trash.append(url)
                                                   try FileManager.default.moveItem(at: url, to: trashFolder.appendingPathComponent(UUID().uuidString))
                                               },
                                               hostHome: hostHome)
        await controller.refreshAvailability()
        let work = try await controller.create(name: "Work")
        try require(!controller.needsRestart(work.id), "A new environment has nothing to restart")

        var renamed = work
        renamed.name = "Office"
        renamed.symbol = .briefcase
        try controller.update(renamed)
        try require(!controller.needsRestart(work.id) && store.environment(work.id)?.name == "Office", "Renaming doesn't ask for a restart")

        var edited = renamed
        guard var spec = edited.container else { throw WorkspaceError(message: "FAIL: container spec") }
        spec.variables = ["API_URL": "http://localhost:3000"]
        edited.kind = .container(spec)
        try controller.update(edited)
        try require(controller.needsRestart(work.id), "New variables ask for a restart")
        var badSpec = spec
        badSpec.variables = ["1BAD": "x"]
        var bad = edited
        bad.kind = .container(badSpec)
        let invalid = await throwsError { try controller.update(bad) }
        try require(invalid != nil && store.environment(work.id)?.container?.variables == ["API_URL": "http://localhost:3000"],
                    "An invalid variable name is refused and nothing changes")
        try await controller.restart(work.id)
        try require(!controller.needsRestart(work.id) && engine.container(spec.containerName)?.creation.environment == ["API_URL": "http://localhost:3000"],
                    "Restarting recreates the container with the variables")

        spec.cpus = 3
        edited.kind = .container(spec)
        try controller.update(edited)
        try require(controller.needsRestart(work.id), "Changing the CPUs asks for a restart")
        spec.cpus = nil
        edited.kind = .container(spec)
        try controller.update(edited)
        try require(!controller.needsRestart(work.id), "Going back to the running configuration clears the restart")
        spec.skipsPermissions = true
        edited.kind = .container(spec)
        try controller.update(edited)
        try require(!controller.needsRestart(work.id), "The permission override doesn't need a restart")

        let managed = try controller.addSharedVolume(named: " Docs ", source: .managed, access: [work.id: .readOnly, HekaEnvironment.mainID: .readWrite])
        let managedFolder = EnvironmentDisk.sharedVolumesDirectory(in: directory).appendingPathComponent("Docs", isDirectory: true)
        let permissions = (try fm.attributesOfItem(atPath: managedFolder.path)[.posixPermissions] as? Int) ?? 0
        try require(managed.name == "Docs" && managed.isManaged && managed.hostPath == managedFolder.standardizedFileURL.path && permissions == 0o700
                    && store.sharedVolumes == [managed], "A managed volume gets a private folder in Heka's folder")
        try require(controller.needsRestart(work.id), "A new volume asks for a restart")
        let hostMounts = try EnvironmentMounts.mounts(for: edited, sharedVolumes: store.sharedVolumes, applicationDirectory: directory)
        try require(hostMounts.contains(ContainerMount(source: managedFolder.standardizedFileURL.path, target: "/shared/Docs", readOnly: true)),
                    "The volume is mounted read-only where it's read-only")
        try require(managed.accessSummary(in: store.allEnvironments).contains("Office (read only)"), "The access summary lists the environments: \(managed.accessSummary(in: store.allEnvironments))")
        let duplicate = await throwsError { _ = try controller.addSharedVolume(named: "docs", source: .managed, access: [:]) }
        try require(duplicate != nil && store.sharedVolumes.count == 1, "Volume names stay unique")
        let slash = await throwsError { _ = try controller.addSharedVolume(named: "a/b", source: .managed, access: [:]) }
        try require(slash != nil && !fm.fileExists(atPath: EnvironmentDisk.sharedVolumesDirectory(in: directory).appendingPathComponent("a").path),
                    "An invalid name creates no folder")

        try await controller.restart(work.id)
        try require(!controller.needsRestart(work.id), "Restarting applies the volume")
        var revoked = managed
        revoked.access[work.id] = nil
        try store.update(revoked)
        try require(controller.needsRestart(work.id), "Removing access asks for a restart")

        let environmentHome = EnvironmentDisk.home(for: work.id, in: directory)
        let refusals: [(URL, String)] = [(environmentHome.appendingPathComponent("Developer"), "inside an environment home"),
                                         (EnvironmentDisk.environmentsDirectory(in: directory), "the environments folder"),
                                         (directory, "a folder containing the environments"),
                                         (hostHome, "the whole home folder"),
                                         (URL(fileURLWithPath: "/"), "the whole disk"),
                                         (directory.appendingPathComponent("missing"), "a folder that doesn't exist"),
                                         (directory.appendingPathComponent("Inside", isDirectory: true), "inside Heka's folder"),
                                         (EnvironmentDisk.sharedVolumesDirectory(in: directory), "Heka's managed volumes folder"),
                                         (managedFolder.appendingPathComponent("Nested", isDirectory: true), "nested in another volume")]
        try fm.createDirectory(at: directory.appendingPathComponent("Inside", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: managedFolder.appendingPathComponent("Nested", isDirectory: true), withIntermediateDirectories: true)
        for (url, label) in refusals {
            let refused = await throwsError { _ = try controller.addSharedVolume(named: "Bad", source: .folder(url), access: [:]) }
            try require(refused != nil && store.sharedVolumes.count == 1, "A volume can't be \(label)")
        }
        let mine = hostHome.appendingPathComponent("Projects/Shared", isDirectory: true)
        try fm.createDirectory(at: mine, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: mine.appendingPathComponent("note.txt"))
        let chosen = try controller.addSharedVolume(named: "Notes", source: .folder(mine), access: [work.id: .readWrite])
        try require(!chosen.isManaged && chosen.hostPath == mine.standardizedFileURL.path, "A chosen folder is used as is")
        let nested = mine.appendingPathComponent("Nested", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let overlapping = await throwsError { _ = try controller.addSharedVolume(named: "Nested", source: .folder(nested), access: [:]) }
        try require(overlapping != nil && store.sharedVolumes.count == 2, "A folder inside another shared volume is refused")

        let swapped = hostHome.appendingPathComponent("Swapped", isDirectory: true)
        try fm.createDirectory(at: swapped, withIntermediateDirectories: true)
        let swappedVolume = try controller.addSharedVolume(named: "Swapped", source: .folder(swapped), access: [work.id: .readWrite])
        try fm.removeItem(at: swapped)
        try fm.createSymbolicLink(at: swapped, withDestinationURL: hostHome)
        try require(SharedVolumeFolders.mountable(store.sharedVolumes, applicationDirectory: directory, hostHome: hostHome).map(\.id) == [revoked.id, chosen.id],
                    "A volume whose folder became a link to the home folder isn't mounted")
        try controller.deleteSharedVolume(swappedVolume.id)

        try controller.deleteSharedVolume(chosen.id)
        try require(trash.value.isEmpty && fm.fileExists(atPath: mine.appendingPathComponent("note.txt").path) && store.sharedVolumes == [revoked],
                    "Deleting a volume never touches the user's folder")
        try Data("kept".utf8).write(to: managedFolder.appendingPathComponent("kept.txt"))
        try controller.deleteSharedVolume(managed.id)
        try require(trash.value.count == 1 && trash.value[0].standardizedFileURL.path.hasSuffix("/volumes/Shared/Docs") && !fm.fileExists(atPath: managedFolder.path) && store.sharedVolumes.isEmpty,
                    "Deleting a managed volume moves its folder to the Trash")
        try require(controller.needsRestart(work.id), "The running container keeps its mount until it restarts")
        print("PASS environment variables, volumes and restart detection")
    }

    @MainActor static func busyEnvironments(in directory: URL) async throws {
        let fm = FileManager.default
        let suite = "heka-environment-busy-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let hostHome = directory.appendingPathComponent("mac", isDirectory: true)
        try fm.createDirectory(at: hostHome.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: hostHome.appendingPathComponent(".claude/settings.json"))
        let store = EnvironmentStore(fileURL: EnvironmentDisk.fileURL(in: directory), defaults: defaults)
        let engine = GatedEngine(base: FakeContainerEngine())
        let controller = EnvironmentController(store: store, engineFactory: { _ in engine }, facts: { facts() },
                                               routing: EnvironmentRouting(applicationDirectory: directory), applicationDirectory: directory,
                                               trashItem: { try FileManager.default.removeItem(at: $0) }, hostHome: hostHome)
        let deleted = OSAllocatedUnfairLock<[UUID]>(initialState: [])
        controller.environmentDeleted = { id in deleted.withLock { $0.append(id) } }
        await controller.refreshAvailability()

        let work = try controller.add(name: "Work", template: .mainConfiguration)
        let copied = controller.homeFolder(for: work.id).appendingPathComponent(".claude/settings.json")
        try require(controller.templateReports[work.id] == nil, "The template isn't copied on the main actor while the environment is added")
        try await controller.start(work.id)
        try require(fm.fileExists(atPath: copied.path) && controller.templateReports[work.id]?.copied.isEmpty == false,
                    "The template is copied before the environment starts")

        engine.hold(.stop)
        let stopping = Task { try await controller.stop(work.id) }
        await engine.waitUntilEntered(.stop)
        let refusedWhileStopping = await throwsError { try await controller.ensureRunning(work.id) }
        try require(refusedWhileStopping as? EnvironmentLifecycleError == .stopping("Work"), "An environment that is stopping isn't started again")
        engine.release(.stop)
        try await stopping.value
        try require(store.state(of: work.id) == .stopped, "The stop finishes")
        try await controller.ensureRunning(work.id)
        try require(store.state(of: work.id) == .running, "Once stopped, the environment can start again")

        engine.hold(.delete)
        let deleting = Task { try await controller.delete(work.id, keepHome: false) }
        await engine.waitUntilEntered(.delete)
        let refusedWhileDeleting = await throwsError { try await controller.ensureRunning(work.id) }
        try require(refusedWhileDeleting as? EnvironmentLifecycleError == .deleting("Work"), "An environment being deleted is never started again")
        engine.release(.delete)
        try await deleting.value
        let containers = engine.base.containers
        try require(store.environment(work.id) == nil && containers.isEmpty && deleted.withLock { $0 } == [work.id],
                    "Deleting leaves no container behind and tells the app the environment is gone")
        print("PASS environment busy states and background template")
    }

    @MainActor static func launchAvailability(in directory: URL) async throws {
        let suite = "heka-environment-launch-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = EnvironmentStore(fileURL: EnvironmentDisk.fileURL(in: directory), defaults: defaults)
        let engine = FakeContainerEngine()
        let controller = EnvironmentController(store: store, engineFactory: { _ in engine }, facts: { facts() },
                                               routing: EnvironmentRouting(applicationDirectory: directory), applicationDirectory: directory)
        await controller.prepareAvailability()
        try require(store.availability == nil && engine.calls.isEmpty && store.showsContainers,
                    "Without environments, launching checks only the Mac and runs no container command")
        let intel = EnvironmentStore(fileURL: EnvironmentDisk.fileURL(in: directory), defaults: defaults)
        let unsupported = EnvironmentController(store: intel, engineFactory: { _ in engine },
                                                facts: { SystemFacts(isAppleSilicon: false, osMajorVersion: 26, containerExecutable: nil) },
                                                routing: EnvironmentRouting(applicationDirectory: directory), applicationDirectory: directory)
        await unsupported.prepareAvailability()
        try require(intel.offers(.ssh) && intel.offers(.workspace) && !intel.offers(.container) && !intel.showsContainers,
                    "An unsupported Mac still offers workspaces and SSH hosts but hides containers")
        try store.add(HekaEnvironment(containerNamed: "Work"))
        await controller.prepareAvailability()
        try require(store.availability == .ready && engine.operations.contains(.version), "With environments, launching checks the container tool")
        print("PASS environment launch availability")
    }

    static func template(in directory: URL) throws {
        let fm = FileManager.default
        let source = directory.appendingPathComponent("source", isDirectory: true)
        let target = directory.appendingPathComponent("target", isDirectory: true)
        func write(_ relative: String, _ text: String, in root: URL) throws {
            let url = root.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        for (path, text) in [(".claude/settings.json", "{}"), (".claude/CLAUDE.md", "rules"), (".claude/agents/reviewer.md", "agent"),
                             (".claude/commands/ship.md", "command"), (".claude/skills/demo/SKILL.md", "skill"),
                             (".claude/.credentials.json", "SECRET"), (".claude/history.jsonl", "history"),
                             (".claude/projects/p/session.jsonl", "session"), (".claude/skills/demo/cache.db", "db"),
                             (".codex/config.toml", "model = \"x\""), (".codex/AGENTS.md", "codex rules"), (".codex/auth.json", "SECRET"),
                             (".codex/sessions/a.jsonl", "session"), (".agents/skills/shared/SKILL.md", "skill"),
                             (".config/opencode/opencode.json", "{}"), (".config/opencode/agent/a.md", "agent"),
                             (".config/opencode/command/c.md", "command"), (".config/opencode/auth.json", "SECRET"),
                             (".copilot/config.json", "{\"token\": \"SECRET\"}"), (".ssh/id_ed25519", "SECRET")] {
            try write(path, text, in: source)
        }
        try fm.createSymbolicLink(at: source.appendingPathComponent(".claude/skills/outside"), withDestinationURL: directory)
        try write("outside.md", "outside", in: directory)
        try fm.createSymbolicLink(at: source.appendingPathComponent(".claude/commands/link.md"),
                                  withDestinationURL: directory.appendingPathComponent("outside.md"))
        try write(".claude.json", "{\"oauthAccount\": {\"email\": \"me@example.com\"}, \"mcpServers\": {\"docs\": {\"command\": \"docs-mcp\"}}}", in: source)
        try write(".claude.json", "{\"theme\": \"dark\", \"mcpServers\": {\"local\": {\"command\": \"local-mcp\"}}}", in: target)

        let clean = EnvironmentTemplate.clean.apply(from: source, to: target)
        try require(clean.isEmpty && !fm.fileExists(atPath: target.appendingPathComponent(".claude/settings.json").path), "The clean template copies nothing")

        let report = EnvironmentTemplate.mainConfiguration.apply(from: source, to: target)
        for path in [".claude/settings.json", ".claude/CLAUDE.md", ".claude/agents/reviewer.md", ".claude/commands/ship.md", ".claude/skills/demo/SKILL.md",
                     ".codex/config.toml", ".codex/AGENTS.md", ".agents/skills/shared/SKILL.md", ".config/opencode/opencode.json",
                     ".config/opencode/agent/a.md", ".config/opencode/command/c.md"] {
            try require(fm.fileExists(atPath: target.appendingPathComponent(path).path), "The template copies \(path)")
        }
        for path in [".claude/.credentials.json", ".claude/history.jsonl", ".claude/projects", ".claude/skills/demo/cache.db", ".codex/auth.json",
                     ".codex/sessions", ".config/opencode/auth.json", ".copilot", ".ssh", ".claude/skills/outside", ".claude/commands/link.md"] {
            try require(!fm.fileExists(atPath: target.appendingPathComponent(path).path), "The template never copies \(path)")
        }
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: target.appendingPathComponent(".claude.json"))) as? [String: Any]
        let servers = object?["mcpServers"] as? [String: Any]
        try require(object?["theme"] as? String == "dark" && object?["oauthAccount"] == nil && Set(servers?.keys.map { $0 } ?? []) == ["docs", "local"],
                    "Only mcpServers are merged into the existing .claude.json")
        try require(report.copied.contains("~/.claude/settings.json") && report.copied.contains("~/.claude.json (MCP servers)") && report.failed.isEmpty,
                    "The report lists what was copied: \(report)")
        let permissions = (try fm.attributesOfItem(atPath: target.appendingPathComponent(".claude/settings.json").path)[.posixPermissions] as? Int) ?? 0
        try require(permissions == 0o600, "Copied files are private")

        try templateSecrets(in: directory.appendingPathComponent("secrets", isDirectory: true))

        let custom = directory.appendingPathComponent("custom", isDirectory: true)
        let customTarget = directory.appendingPathComponent("customTarget", isDirectory: true)
        try write("settings.json", "{\"custom\": true}", in: custom)
        _ = EnvironmentTemplate.mainConfiguration.apply(from: source, to: customTarget, environment: ["CLAUDE_CONFIG_DIR": custom.path])
        try require((try? String(contentsOf: customTarget.appendingPathComponent(".claude/settings.json"), encoding: .utf8)) == "{\"custom\": true}",
                    "CLAUDE_CONFIG_DIR is respected")
        print("PASS environment template")
    }

    static func templateSecrets(in directory: URL) throws {
        let fm = FileManager.default
        let source = directory.appendingPathComponent("source", isDirectory: true)
        let target = directory.appendingPathComponent("target", isDirectory: true)
        func write(_ relative: String, _ text: String) throws {
            let url = source.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func read(_ relative: String) -> String {
            (try? String(contentsOf: target.appendingPathComponent(relative), encoding: .utf8)) ?? ""
        }
        try write(".claude/settings.json", #"{"model": "opus", "env": {"ANTHROPIC_API_KEY": "SECRET1"}, "apiKeyHelper": "SECRET2", "mcpServers": {"s": {"command": "x", "env": {"T": "SECRET3"}}}}"#)
        try write(".claude.json", #"{"mcpServers": {"web": {"url": "https://example.com", "headers": {"Authorization": "SECRET4"}}, "cli": {"command": "c", "env": {"K": "SECRET5"}}}}"#)
        try write(".config/opencode/opencode.jsonc", """
        {
          // comment with SECRET-free text
          "provider": {"anthropic": {"options": {"apiKey": "SECRET6", "baseURL": "https://api.example.com"}}},
          "mcp": {"tool": {"type": "local", "environment": {"K": "SECRET7"}, "headers": {"X": "SECRET8"}}},
          /* block */ "theme": "dark",
        }
        """)
        try write(".codex/config.toml", """
        model = "gpt"
        [mcp_servers.docs]
        command = "docs"
        env = { TOKEN = "SECRET9" }
        bearer_token = "SECRET10"
        args = [
          "--flag",
        ]
        [mcp_servers.docs.env]
        API_KEY = "SECRET11"
        [mcp_servers.web]
        url = "https://example.com"
        http_headers = { "Authorization" = "SECRET12" }
        experimental_bearer_token = \"\"\"
        SECRET13
        \"\"\"
        [shell_environment_policy]
        set = { KEY = "SECRET14" }
        [profiles.fast]
        model = "fast"
        """)
        for name in [".env", ".env.local", "server.pem", "signing.key", "cert.p12", "id_ed25519"] {
            try write(".claude/skills/demo/\(name)", "SECRET-FILE")
        }
        try write(".claude/skills/demo/SKILL.md", "skill")
        try write(".config/opencode/opencode.json", #"{"theme": "light"}"#)

        let report = EnvironmentTemplate.mainConfiguration.apply(from: source, to: target)
        let copied = [".claude/settings.json", ".claude.json", ".config/opencode/opencode.jsonc", ".codex/config.toml"].map(read).joined()
        try require(!copied.contains("SECRET"), "Secrets are never copied into an environment: \(copied)")
        try require(read(".claude/settings.json").contains("opus") && read(".claude.json").contains("example.com")
                    && read(".config/opencode/opencode.jsonc").contains("https://api.example.com") && read(".config/opencode/opencode.jsonc").contains("dark"),
                    "Everything else in the configuration is kept")
        let toml = read(".codex/config.toml")
        try require(toml.contains("model = \"gpt\"") && toml.contains("[mcp_servers.docs]") && toml.contains("command = \"docs\"")
                    && toml.contains("\"--flag\",") && toml.contains("[mcp_servers.web]") && toml.contains("url = \"https://example.com\"")
                    && toml.contains("[profiles.fast]") && toml.contains("model = \"fast\"") && !toml.contains("[mcp_servers.docs.env]"),
                    "The Codex configuration keeps its other tables and keys: \(toml)")
        try require(read(".config/opencode/opencode.json") == #"{"theme": "light"}"#, "A file without secrets is copied as is")
        for name in [".env", ".env.local", "server.pem", "signing.key", "cert.p12", "id_ed25519"] {
            try require(!fm.fileExists(atPath: target.appendingPathComponent(".claude/skills/demo/\(name)").path), "The secret file \(name) is left out")
        }
        try require(fm.fileExists(atPath: target.appendingPathComponent(".claude/skills/demo/SKILL.md").path), "The rest of the folder is copied")
        let withheld = Set(report.withheld)
        try require(withheld.isSuperset(of: ["~/.claude/settings.json", "~/.claude.json", "~/.config/opencode/opencode.jsonc", "~/.codex/config.toml",
                                              "~/.claude/skills/demo/.env", "~/.claude/skills/demo/id_ed25519"])
                    && !withheld.contains("~/.config/opencode/opencode.json") && !withheld.contains("~/.claude/skills/demo/SKILL.md"),
                    "The report lists what was left out: \(report.withheld)")
        print("PASS environment template secrets")
    }
}

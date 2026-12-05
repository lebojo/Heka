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
        try require(labels == ["heka.environment": work.id.uuidString, "heka.mounts": EnvironmentMounts.fingerprint(bare)], "Labels carry the id and fingerprint")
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
        let volumeFolder = directory.appendingPathComponent("Volume", isDirectory: true)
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
}

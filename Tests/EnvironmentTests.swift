import Foundation
import os
import Synchronization

private final class EngineRequests: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    func record() { count.withLock { $0 += 1 } }
    var value: Int { count.withLock { $0 } }
}

private final class ProgressLog: Sendable {
    private let lines = OSAllocatedUnfairLock<[String]>(initialState: [])
    func append(_ line: String) { lines.withLock { $0.append(line) } }
    var value: [String] { lines.withLock { $0 } }
}

@main struct EnvironmentTests {
    static func require(_ condition: @autoclosure () async throws -> Bool, _ message: String) async throws {
        if try await !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    static func refused(_ operation: () throws -> Any) -> Bool {
        do {
            _ = try operation()
            return false
        } catch ContainerEngineError.invalidArgument { return true }
        catch { return false }
    }

    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: "Tests/fixtures/container").appendingPathComponent(name))
    }

    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: WorkspacePath.canonical(fm.temporaryDirectory))
            .appendingPathComponent("heka-environment-tests-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        try await versions()
        try await arguments()
        try await decoding()
        try await pathMaps()
        try await support()
        try await configuration()
        try await disk(in: root.appendingPathComponent("disk", isDirectory: true))
        try await store(in: root.appendingPathComponent("store", isDirectory: true))
        try await workspaces(in: root.appendingPathComponent("local", isDirectory: true))
        try await fakeEngine()
        try await cliEngine(in: root.appendingPathComponent("cli", isDirectory: true))
        try await routing(in: root.appendingPathComponent("routing", isDirectory: true))
    }

    static func routing(in applicationDirectory: URL) async throws {
        let routing = EnvironmentRouting(applicationDirectory: applicationDirectory)
        let environment = HekaEnvironment(containerNamed: "Work")
        let home = EnvironmentDisk.home(for: environment.id, in: applicationDirectory)
        try await require(routing.environmentID(forHostPath: home.path) == environment.id, "The home folder routes to its environment")
        try await require(routing.environmentID(forHostPath: home.appendingPathComponent("Developer/repo").path) == environment.id,
                          "A project inside the home routes to its environment")
        try await require(routing.environmentID(forHostPath: EnvironmentDisk.mailbox(for: environment.id, in: applicationDirectory).path) == nil,
                          "The mailbox isn't a project location")
        try await require(routing.environmentID(forHostPath: "/Users/someone/Developer/repo") == nil, "Host paths stay on This Mac")
        try await require(routing.environmentID(forHostPath: home.path + "x/repo") == nil, "Prefixes respect path boundaries")
        try await require(routing.target(forHostPath: home.path) == nil, "No target before the controller publishes one")
        let fm = FileManager.default
        let outside = applicationDirectory.deletingLastPathComponent().appendingPathComponent("routing-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: outside) }
        try fm.createDirectory(at: home.appendingPathComponent("Developer", isDirectory: true), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent("Developer/escape"), withDestinationURL: outside)
        try await require(routing.placement(ofHostPath: home.appendingPathComponent("Developer/escape/repo").path) == .unroutable
                          && routing.environmentID(forHostPath: home.appendingPathComponent("Developer/escape").path) == nil,
                          "A link planted in the home that leads out of it is never treated as This Mac")
        try await require(routing.placement(ofHostPath: EnvironmentDisk.mailbox(for: environment.id, in: applicationDirectory).path) == .unroutable
                          && routing.placement(ofHostPath: EnvironmentDisk.environmentsDirectory(in: applicationDirectory).path) == .unroutable,
                          "Anything else under Environments is unroutable, not This Mac")
        let shortcut = outside.appendingPathComponent("shortcut")
        try fm.createSymbolicLink(at: shortcut, withDestinationURL: home.appendingPathComponent("Developer", isDirectory: true))
        try await require(routing.environmentID(forHostPath: shortcut.path) == environment.id, "A host link into a home routes by where it leads")
        let canonicalHome = WorkspacePath.canonical(home)
        try await require(routing.environmentID(forHostPath: canonicalHome + "/Developer") == environment.id
                          && routing.canonicalHome(of: environment.id) == canonicalHome, "Canonical and plain paths route the same way")
        try await require(routing.placement(ofHostPath: outside.path) == .host, "Folders outside Heka's environments stay on This Mac")
        let empty = applicationDirectory.deletingLastPathComponent().appendingPathComponent("routing-empty-\(UUID().uuidString)", isDirectory: true)
        let emptyRouting = EnvironmentRouting(applicationDirectory: empty)
        try await require(emptyRouting.placement(ofHostPath: shortcut.path) == .host
                          && emptyRouting.placement(ofHostPath: EnvironmentDisk.mailbox(for: environment.id, in: empty).path) == .unroutable
                          && emptyRouting.owner(ofHostPath: EnvironmentDisk.mailbox(for: environment.id, in: empty).path) == nil
                          && emptyRouting.owner(ofHostPath: outside.path) == HekaEnvironment.mainID,
                          "Without an Environments folder, host paths skip resolution and lexical paths are still refused")
        try await moveOut(home: home, outside: outside)
        guard let spec = environment.container else { throw WorkspaceError(message: "FAIL: container spec") }
        let engine = FakeContainerEngine()
        routing.update([EnvironmentTarget(environment: environment, spec: spec, engine: engine,
                                          pathMap: EnvironmentPathMap(hostHome: home.path), hostHome: home)])
        try await require(routing.target(forHostPath: home.appendingPathComponent("Developer").path)?.containerName == spec.containerName,
                          "Published targets are found by path")
        try await require(routing.target(for: HekaEnvironment.mainID) == nil, "This Mac never has a container target")
        let refused: Bool
        do {
            try await routing.ensureRunning(environment.id)
            refused = false
        } catch { refused = true }
        try await require(refused, "Starting without a starter fails clearly")
        let started = Mutex<[UUID]>([])
        routing.setStarter { id in started.withLock { $0.append(id) } }
        try await routing.ensureRunning(environment.id)
        try await routing.ensureRunning(HekaEnvironment.mainID)
        try await require(started.withLock { $0 } == [environment.id], "The starter runs for containers only")
        let exec = routing.target(for: environment.id)?.exec(["git", "status"], workingDirectory: "/home/heka/Developer/repo")
        try await require(exec?.user == ContainerSpec.user && exec?.container == spec.containerName, "Exec helpers default to the heka user")
        print("PASS environment routing")
    }

    static func versions() async throws {
        try await require(ContainerVersion("1.7.1") == ContainerVersion(major: 1, minor: 7, patch: 1), "A plain version parses")
        try await require(ContainerVersion("container CLI version 1.7.1 (build: release, commit: abc1234)") == ContainerVersion(major: 1, minor: 7, patch: 1),
                    "The --version sentence parses")
        try await require(ContainerVersion("v2.0") == ContainerVersion(major: 2, minor: 0), "A version without patch parses")
        try await require(ContainerVersion("container version") == nil && ContainerVersion("") == nil, "Text without a version is refused")
        try await require(ContainerVersion(major: 1, minor: 7) < ContainerVersion(major: 1, minor: 7, patch: 1)
                    && ContainerVersion(major: 1, minor: 10) > ContainerVersion(major: 1, minor: 9, patch: 9)
                    && ContainerVersion(major: 0, minor: 99) < EnvironmentSupport.minimumVersion, "Versions compare numerically")
        try await require(ContainerVersion(major: 1, minor: 7).description == "1.7.0", "Versions print with three components")
        print("PASS container versions")
    }

    static func arguments() async throws {
        try await require(ContainerArguments.systemVersion == ["system", "version", "--format", "json"]
                    && ContainerArguments.systemStatus == ["system", "status", "--format", "json"]
                    && ContainerArguments.list == ["list", "--all", "--format", "json"], "Read commands ask for JSON")
        try await require(try ContainerArguments.inspect("heka-env-1a2b3c4d") == ["inspect", "heka-env-1a2b3c4d"], "Inspect names one container")
        try await require(try ContainerArguments.start("heka-env-1") == ["start", "heka-env-1"]
                    && ContainerArguments.stop("heka-env-1", timeout: 4.2) == ["stop", "--time", "5", "heka-env-1"]
                    && ContainerArguments.delete("heka-env-1", force: false) == ["delete", "heka-env-1"]
                    && ContainerArguments.delete("heka-env-1", force: true) == ["delete", "--force", "heka-env-1"], "Lifecycle commands")
        try await require(try ContainerArguments.pull("ghcr.io/owner/image:1.0") == ["image", "pull", "ghcr.io/owner/image:1.0"]
                    && ContainerArguments.imageInspect("debian") == ["image", "inspect", "debian"], "Image commands")
        try await require(try ContainerArguments.createNetwork("heka-1") == ["network", "create", "heka-1"]
                    && ContainerArguments.deleteNetwork("heka-1") == ["network", "delete", "heka-1"], "Network commands")

        try await require(try ContainerArguments.mount(ContainerMount(source: "/Users/me/Env Home", target: "/home/heka"))
                    == "type=bind,source=/Users/me/Env Home,target=/home/heka", "A bind mount keeps spaces")
        try await require(try ContainerArguments.mount(ContainerMount(source: "/data", target: "/shared/data", readOnly: true))
                    == "type=bind,source=/data,target=/shared/data,readonly", "A read-only mount ends with readonly")
        try await require(refused { try ContainerArguments.mount(ContainerMount(source: "/a,b", target: "/x")) }
                    && refused { try ContainerArguments.mount(ContainerMount(source: "/a", target: "/x,readonly")) }
                    && refused { try ContainerArguments.mount(ContainerMount(source: "relative", target: "/x")) }, "Commas and relative mount paths are refused")

        let creation = ContainerCreation(name: "heka-env-1a2b3c4d", image: ContainerSpec.defaultImage,
                                         mounts: [ContainerMount(source: "/host/home", target: "/home/heka"),
                                                  ContainerMount(source: "/host/shared", target: "/shared/docs", readOnly: true)],
                                         cpus: 4, memory: "4G", environment: ["TZ": "UTC", "LANG": "C.UTF-8"], forwardsSSHAgent: true,
                                         network: "heka-1a2b3c4d", labels: ["heka.environment": "id", "heka.version": "1"])
        let expected = ["create", "--name", "heka-env-1a2b3c4d", "--cpus", "4", "--memory", "4G", "-e", "LANG=C.UTF-8", "-e", "TZ=UTC", "--ssh",
                        "--network", "heka-1a2b3c4d", "--label", "heka.environment=id", "--label", "heka.version=1",
                        "--mount", "type=bind,source=/host/home,target=/home/heka", "--mount", "type=bind,source=/host/shared,target=/shared/docs,readonly",
                        ContainerSpec.defaultImage] + ContainerCreation.idleCommand
        try await require(try ContainerArguments.create(creation) == expected, "Create passes every flag in a stable order, then the image and the idle command")
        let minimal = ContainerCreation(name: "heka-env-1", image: "debian")
        try await require(try ContainerArguments.create(minimal) == ["create", "--name", "heka-env-1", "debian"] + ContainerCreation.idleCommand,
                    "Create without options passes only the name, the image and the idle command")
        var invalid = minimal
        invalid.cpus = 0
        try await require(refused { try ContainerArguments.create(invalid) }, "Zero CPUs are refused")
        invalid = minimal
        invalid.memory = "4 GB"
        try await require(refused { try ContainerArguments.create(invalid) }, "An invalid memory size is refused")
        invalid = minimal
        invalid.environment = ["BAD-NAME": "1"]
        try await require(refused { try ContainerArguments.create(invalid) }, "An invalid variable name is refused")
        invalid = minimal
        invalid.image = "--privileged"
        try await require(refused { try ContainerArguments.create(invalid) }, "An image that looks like a flag is refused")
        invalid = minimal
        invalid.name = "-x"
        try await require(refused { try ContainerArguments.create(invalid) } && refused { try ContainerArguments.start("a b") }, "Invalid container names are refused")
        invalid = minimal
        invalid.command = []
        try await require(refused { try ContainerArguments.create(invalid) }, "An empty command is refused")

        let exec = ContainerExec(container: "heka-env-1", command: ["git", "status", "--porcelain"], user: "heka", workingDirectory: "/home/heka/Developer/app",
                                 environment: [.init(name: "HOME", value: "/home/heka"), .init(name: "A", value: "x=y z")], interactive: true, tty: true)
        try await require(try ContainerArguments.exec(exec) == ["exec", "-i", "-t", "-u", "heka", "-w", "/home/heka/Developer/app",
                                                          "-e", "HOME=/home/heka", "-e", "A=x=y z", "heka-env-1", "git", "status", "--porcelain"],
                    "Exec orders -i, -t, -u, -w and -e before the container and keeps the variable order")
        try await require(try ContainerArguments.exec(ContainerExec(container: "heka-env-1", command: ["true"])) == ["exec", "heka-env-1", "true"],
                    "A plain exec has no flags")
        try await require(refused { try ContainerArguments.exec(ContainerExec(container: "heka-env-1", command: [])) }
                    && refused { try ContainerArguments.exec(ContainerExec(container: "heka-env-1", command: ["true"], workingDirectory: "relative")) }
                    && refused { try ContainerArguments.exec(ContainerExec(container: "heka-env-1", command: ["true"], user: "heka; rm")) },
                    "Exec refuses an empty command, a relative directory and an invalid user")
        let engine = FakeContainerEngine(executable: URL(fileURLWithPath: "/opt/container"))
        try await require(try engine.execCommandLine(ContainerExec(container: "heka-env-1", command: ["sh"])) == ["/opt/container", "exec", "heka-env-1", "sh"],
                    "The command line starts with the engine's executable")
        print("PASS container arguments")
    }

    static func decoding() async throws {
        try await require(try ContainerJSON.version(from: fixture("system-version.json")) == ContainerVersion(major: 1, minor: 7, patch: 1),
                    "system version fixture decodes")
        try await require(ContainerVersion(String(decoding: try fixture("version.txt"), as: UTF8.self)) == ContainerVersion(major: 1, minor: 7, patch: 1),
                    "--version fixture parses")
        let mixed = Data(#"[{"appName":"container-apiserver","version":"1.8.0"},{"appName":"container","version":"1.7.2","extra":true}]"#.utf8)
        try await require(try ContainerJSON.version(from: mixed) == ContainerVersion(major: 1, minor: 7, patch: 2), "The CLI entry wins over the API server")
        try await require(try ContainerJSON.version(from: Data(#"{"appName":"container","version":"1.9.0"}"#.utf8)) == ContainerVersion(major: 1, minor: 9),
                    "A single version object decodes")
        do {
            _ = try ContainerJSON.version(from: Data("garbage".utf8))
            throw WorkspaceError(message: "FAIL: garbage version accepted")
        } catch ContainerEngineError.invalidOutput {}

        try await require(ContainerJSON.serviceStatus(from: try fixture("system-status.json")) == .running, "system status fixture decodes")
        try await require(ContainerJSON.serviceStatus(from: Data(#"{"status":"stopped"}"#.utf8)) == .stopped
                    && ContainerJSON.serviceStatus(from: Data(#"{"running":false}"#.utf8)) == .stopped
                    && ContainerJSON.serviceStatus(from: Data(#"{"other":1}"#.utf8)) == .running
                    && ContainerJSON.serviceStatus(from: Data("not json".utf8)) == .running, "Status falls back to the exit code")

        let listed = try ContainerJSON.containers(from: fixture("ls.json"))
        try await require(listed.count == 2, "ls fixture lists two containers")
        try await require(listed[0] == ContainerSummary(name: "heka-env-1a2b3c4d", state: "running", isRunning: true, ipv4Address: "192.168.64.3",
                                                  image: "docker.io/library/debian:bookworm-slim",
                                                  labels: ["heka.environment": "1A2B3C4D-0000-4000-8000-000000000001"]),
                    "A running container decodes with its address without the prefix length")
        try await require(listed[1].name == "heka-env-5e6f7a8b" && !listed[1].isRunning && listed[1].ipv4Address == nil && listed[1].state == "stopped",
                    "A stopped container has no address")
        let inspected = try ContainerJSON.containers(from: fixture("inspect.json"))
        try await require(inspected.first?.name == "heka-env-1a2b3c4d" && inspected.first?.ipv4Address == "192.168.64.3", "inspect fixture decodes")
        let variants = Data(#"""
        [{"status":"running","configuration":{"id":"a","image":"debian"},"networks":[{"address":"10.0.0.5/16"}],"unknown":{"x":1}},
         {"status":{"state":"Stopped"},"configuration":{"id":"b","labels":{"k":"v"}}},
         {"configuration":{"image":{"reference":"nameless"}}}]
        """#.utf8)
        let decoded = try ContainerJSON.containers(from: variants)
        try await require(decoded.count == 2 && decoded[0].isRunning && decoded[0].ipv4Address == "10.0.0.5" && decoded[0].image == "debian"
                    && !decoded[1].isRunning && decoded[1].labels == ["k": "v"], "Status as a string, top-level networks and unnamed items are handled")
        try await require(try ContainerJSON.containers(from: Data("[]".utf8)).isEmpty && ContainerJSON.containers(from: Data(" \n".utf8)).isEmpty,
                    "Empty output lists nothing")
        do {
            _ = try ContainerJSON.containers(from: Data("{".utf8))
            throw WorkspaceError(message: "FAIL: broken list accepted")
        } catch ContainerEngineError.invalidOutput {}

        let failure = ContainerEngineError.commandFailed(command: "start", exitCode: 1, detail: String(repeating: "x", count: 5_000) + "tail")
        try await require(failure.errorDescription?.hasSuffix("tail") == true && (failure.errorDescription?.count ?? 0) < 2_200,
                    "Failures keep the end of long error output")
        print("PASS container JSON decoding")
    }

    static func pathMaps() async throws {
        let identity = EnvironmentPathMap.identity
        try await require(identity.isIdentity && identity.containerPath(forHost: "/Users/me/app") == "/Users/me/app"
                    && identity.hostPath(forContainer: "/anything") == "/anything", "Main maps every path to itself")
        let home = "/Users/me/Library/Application Support/Heka/Environments/E/home"
        let map = EnvironmentPathMap(hostHome: home + "/", volumes: [(containerPath: "/shared/docs", hostPath: "/Users/me/Docs"),
                                                                     (containerPath: "/home/heka/Developer/linked", hostPath: "/Volumes/Data/linked")])
        try await require(!map.isIdentity, "A container map is not the identity")
        try await require(map.containerPath(forHost: home) == "/home/heka" && map.containerPath(forHost: home + "/") == "/home/heka"
                    && map.containerPath(forHost: home + "/Developer/app") == "/home/heka/Developer/app", "Home paths map, with or without a trailing slash")
        try await require(map.hostPath(forContainer: "/home/heka") == home && map.hostPath(forContainer: "/home/heka/.claude/") == home + "/.claude",
                    "Container home paths map back")
        try await require(map.hostPath(forContainer: "/home/hekaX") == nil && map.hostPath(forContainer: "/home") == nil
                    && map.containerPath(forHost: home + "X/file") == nil, "Prefixes only match whole components")
        try await require(map.hostPath(forContainer: "/shared/docs/a.md") == "/Users/me/Docs/a.md" && map.containerPath(forHost: "/Users/me/Docs") == "/shared/docs",
                    "Shared volumes map both ways")
        try await require(map.hostPath(forContainer: "/home/heka/Developer/linked/src") == "/Volumes/Data/linked/src"
                    && map.containerPath(forHost: "/Volumes/Data/linked/src") == "/home/heka/Developer/linked/src"
                    && map.hostPath(forContainer: "/home/heka/Developer/other") == home + "/Developer/other", "The longest prefix wins")
        try await require(map.containerPath(forHost: "/Users/me/Desktop") == nil && map.hostPath(forContainer: "/etc/passwd") == nil
                    && map.containerPath(forHost: "relative/path") == nil, "Paths outside the mounts are not visible")
        try await require(map.hostPath(forContainer: "/home/heka/../../etc") == nil && map.hostPath(forContainer: "/home/heka/./a/../b") == home + "/b"
                    && map.hostPath(forContainer: "/home//heka") == home, "Dots and repeated slashes are normalized and can't escape a mount")
        let rootMap = EnvironmentPathMap(hostHome: "/host", volumes: [(containerPath: "/", hostPath: "/rootfs")])
        try await require(rootMap.hostPath(forContainer: "/etc/hosts") == "/rootfs/etc/hosts" && rootMap.hostPath(forContainer: "/") == "/rootfs"
                    && rootMap.hostPath(forContainer: "/home/heka/x") == "/host/x", "A root mount matches everything but loses to longer prefixes")

        let environmentID = UUID()
        let volumes = [SharedVolume(name: "docs", hostPath: "/Users/me/Docs", access: [environmentID: .readOnly]),
                       SharedVolume(name: "other", hostPath: "/Users/me/Other", access: [UUID(): .readWrite])]
        let scoped = EnvironmentPathMap(hostHome: home, environmentID: environmentID, sharedVolumes: volumes)
        try await require(scoped.hostPath(forContainer: "/shared/docs/x") == "/Users/me/Docs/x" && scoped.hostPath(forContainer: "/shared/other") == nil
                    && scoped.containerHomeHostPath == home, "Only the volumes this environment can access are mapped")
        try await require(EnvironmentPathMap.unreachable.containerPath(forHost: "/Users") == nil && EnvironmentPathMap.unreachable.hostPath(forContainer: "/") == nil,
                    "An unknown environment sees nothing")
        print("PASS environment path maps")
    }

    static func support() async throws {
        let ready = SystemFacts(isAppleSilicon: true, osMajorVersion: 26, containerExecutable: URL(fileURLWithPath: "/usr/local/bin/container"))
        let requests = EngineRequests()
        let engine = FakeContainerEngine()
        let counting: (URL) -> any ContainerEngine = { _ in requests.record(); return engine }

        var facts = ready
        facts.isAppleSilicon = false
        try await require(await EnvironmentSupport.availability(facts: facts, engine: counting) == .unsupportedHardware, "Intel Macs are unsupported")
        facts = ready
        facts.osMajorVersion = 15
        try await require(await EnvironmentSupport.availability(facts: facts, engine: counting) == .unsupportedOS, "macOS 15 is unsupported")
        try await require(requests.value == 0 && engine.calls.isEmpty, "Hardware and OS checks never touch the engine")
        try await require(!EnvironmentAvailability.unsupportedHardware.isFeatureVisible && !EnvironmentAvailability.unsupportedOS.isFeatureVisible
                    && EnvironmentAvailability.cliMissing.isFeatureVisible && EnvironmentAvailability.serviceStopped.isFeatureVisible,
                    "The feature hides only on unsupported Macs")
        facts = ready
        facts.containerExecutable = nil
        try await require(await EnvironmentSupport.availability(facts: facts, engine: counting) == .cliMissing && requests.value == 0, "A missing CLI is reported")

        engine.setVersion(ContainerVersion(major: 1, minor: 6, patch: 9))
        try await require(await EnvironmentSupport.availability(facts: ready, engine: counting) == .cliTooOld(found: "1.6.9", minimum: "1.7.0"),
                    "An old CLI reports both versions")
        try await require(engine.operations == [.version], "An old CLI stops before the service check")
        engine.setVersion(ContainerVersion(major: 1, minor: 7))
        engine.setServiceStatus(.stopped)
        try await require(await EnvironmentSupport.availability(facts: ready, engine: counting) == .serviceStopped, "A stopped service is reported")
        engine.setServiceStatus(.running)
        try await require(await EnvironmentSupport.availability(facts: ready, engine: counting) == .ready, "Ready when everything is in place")
        engine.fail(.version, with: .commandFailed(command: "system version", exitCode: 1, detail: "XPC connection error"))
        let failed = await EnvironmentSupport.availability(facts: ready, engine: counting)
        guard case .failed(let detail) = failed, detail.contains("XPC connection error") else { throw WorkspaceError(message: "FAIL: engine failures are reported, got \(failed)") }
        try await require(!EnvironmentAvailability.cliMissing.message.isEmpty
                    && EnvironmentAvailability.cliTooOld(found: "1.6.9", minimum: "1.7.0").message.contains("1.6.9"), "Messages are readable")
        print("PASS environment support matrix")
    }

    static func configuration() async throws {
        let id = UUID()
        var environment = HekaEnvironment(containerNamed: "Work", id: id, symbol: .briefcase, tint: .orange)
        try await require(environment.container?.containerName == ContainerSpec.containerName(for: id)
                    && ContainerSpec.containerName(for: id).count == 17
                    && ContainerSpec.containerName(for: id) == "heka-env-" + id.uuidString.lowercased().prefix(8), "Container names derive from the id")
        try await require(environment.container?.image == ContainerSpec.defaultImage && environment.container?.shell == "/bin/bash"
                    && environment.container?.forwardsSSHAgent == false && environment.container?.skipsPermissions == nil, "Container defaults")
        environment.kind = .container(ContainerSpec(image: "ubuntu:24.04", containerName: "heka-env-x", cpus: 2, memory: "2G", shell: "/bin/zsh",
                                                    variables: ["EDITOR": "vim"], forwardsSSHAgent: true, skipsPermissions: false))
        let volume = SharedVolume(name: "docs", hostPath: "/Users/me/Docs", isManaged: true,
                                  access: [id: .readWrite, HekaEnvironment.mainID: .readOnly])
        let configuration = EnvironmentConfiguration(environments: [environment], sharedVolumes: [volume])
        let encoded = try JSONEncoder().encode(configuration)
        try await require(try JSONDecoder().decode(EnvironmentConfiguration.self, from: encoded) == configuration, "The configuration round-trips")
        let text = String(decoding: encoded, as: UTF8.self)
        try await require(text.contains("\"\(id.uuidString)\":\"readWrite\"") && text.contains("\"type\":\"container\""),
                    "Access is keyed by UUID string and kinds are tagged")

        let main = HekaEnvironment.main
        try await require(main.isMain && !main.isContainer && main.container == nil && main.id == UUID(uuidString: "00000000-0000-0000-0000-000000000000"),
                    "Main is the all-zero host environment")
        try await require(try JSONDecoder().decode(HekaEnvironment.self, from: JSONEncoder().encode(main)) == main, "Main round-trips as a host")

        let tolerant = Data(#"""
        {"version":1,"future":"ignored","environments":[{"id":"\#(id.uuidString)","name":"Work","symbol":"not-a-symbol","tint":"plaid",
          "kind":{"type":"container","container":{"containerName":"heka-env-1","unknown":1,"cpus":"many"}}}],
         "sharedVolumes":[{"id":"\#(UUID().uuidString)","name":"docs","hostPath":"/d","access":{"\#(id.uuidString)":"readOnly","bad":"readOnly","\#(UUID().uuidString)":"admin"}}]}
        """#.utf8)
        let decoded = try JSONDecoder().decode(EnvironmentConfiguration.self, from: tolerant)
        let spec = decoded.environments.first?.container
        try await require(decoded.environments.first?.symbol == nil && decoded.environments.first?.tint == nil, "Unknown symbols and tints are dropped")
        try await require(spec?.image == ContainerSpec.defaultImage && spec?.cpus == nil && spec?.shell == "/bin/bash" && spec?.variables == [:],
                    "Missing or invalid optional container fields take their defaults")
        try await require(decoded.sharedVolumes.first?.access == [id: .readOnly] && decoded.sharedVolumes.first?.isManaged == false,
                    "Invalid access entries are dropped")
        try await require(try JSONDecoder().decode(EnvironmentConfiguration.self, from: Data("{}".utf8)) == EnvironmentConfiguration(), "An empty object is an empty configuration")
        do {
            _ = try JSONDecoder().decode(HekaEnvironment.self, from: Data(#"{"id":"\#(id.uuidString)","name":"x","kind":{"type":"cloud"}}"#.utf8))
            throw WorkspaceError(message: "FAIL: unknown kind accepted")
        } catch is DecodingError {}

        try await require(SharedVolume.isValidName("docs") && SharedVolume.isValidName("Team Docs") && SharedVolume.isValidName("é"), "Valid volume names")
        try await require(!["", ".", "..", "a/b", "a,b", "a:b", " lead", "trail ", "line\nbreak"].contains(where: SharedVolume.isValidName), "Invalid volume names")
        try await require(volume.containerPath == "/shared/docs" && volume.access(for: id) == .readWrite, "Volumes mount under /shared")

        let summary = EnvironmentSummary(workspace: HekaWorkspace(defaultFor: environment), in: environment, state: .unavailable("gone"), activeAgents: 2)
        try await require(try JSONDecoder().decode(EnvironmentSummary.self, from: JSONEncoder().encode(summary)) == summary && summary.isContainer,
                    "Summaries round-trip")
        print("PASS environment configuration coding")
    }

    static func disk(in directory: URL) async throws {
        let fm = FileManager.default
        let file = EnvironmentDisk.fileURL(in: directory)
        try await require(file.lastPathComponent == "environments.json" && file.deletingLastPathComponent() == directory, "The file sits next to workspace.json")
        try await require(try EnvironmentDisk.load(from: file) == EnvironmentConfiguration(), "A missing file is an empty configuration")
        let environment = HekaEnvironment(containerNamed: "School")
        let configuration = EnvironmentConfiguration(environments: [environment])
        try EnvironmentDisk.save(configuration, to: file)
        try await require(try EnvironmentDisk.load(from: file) == configuration, "Saved environments load back")
        let permissions = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        try await require(permissions == 0o600, "environments.json is private (0600), got \(String(permissions ?? 0, radix: 8))")
        try EnvironmentDisk.save(EnvironmentConfiguration(), to: file)
        try await require(try fm.contentsOfDirectory(atPath: directory.path) == ["environments.json"], "Atomic saves leave no temporary file")

        try Data(#"{"version":3,"environments":"a new shape"}"#.utf8).write(to: file)
        do {
            _ = try EnvironmentDisk.load(from: file)
            throw WorkspaceError(message: "FAIL: newer environments accepted")
        } catch EnvironmentDiskError.newerVersion(3) {}
        try Data("broken".utf8).write(to: file)
        do {
            _ = try EnvironmentDisk.load(from: file)
            throw WorkspaceError(message: "FAIL: corrupt environments accepted")
        } catch is DecodingError {}

        let id = environment.id
        try EnvironmentDisk.prepareHome(for: id, in: directory)
        let root = EnvironmentDisk.root(for: id, in: directory)
        try await require(root.path == directory.path + "/Environments/" + id.uuidString, "Each environment has its own folder")
        try await require(EnvironmentDisk.home(for: id, in: directory).path == root.path + "/home"
                    && EnvironmentDisk.mailbox(for: id, in: directory).path == root.path + "/mailbox", "Home and mailbox layout")
        for folder in [root, EnvironmentDisk.home(for: id, in: directory), EnvironmentDisk.mailbox(for: id, in: directory)]
            + EnvironmentDisk.homeSubdirectories(for: id, in: directory) {
            let mode = try fm.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
            try await require(mode == 0o700, "\(folder.lastPathComponent) is private (0700)")
        }
        try await require(fm.fileExists(atPath: root.path + "/home/Developer") && fm.fileExists(atPath: root.path + "/home/.heka")
                    && fm.fileExists(atPath: root.path + "/home/.cache/heka"), "The home has Developer, .heka and .cache/heka")
        try EnvironmentDisk.prepareHome(for: id, in: directory)
        try await require(EnvironmentDisk.sharedVolumesDirectory(in: directory).path == directory.path + "/Shared", "Managed volumes live in Shared")

        let planted = HekaEnvironment(containerNamed: "Planted").id
        let plantedHome = EnvironmentDisk.home(for: planted, in: directory)
        let outside = directory.deletingLastPathComponent().appendingPathComponent("disk-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        defer { try? fm.removeItem(at: outside) }
        try fm.createDirectory(at: plantedHome, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: plantedHome.appendingPathComponent(".cache"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: plantedHome.appendingPathComponent("Developer"), withDestinationURL: outside)
        try EnvironmentDisk.prepareHome(for: planted, in: directory)
        let outsideMode = try fm.attributesOfItem(atPath: outside.path)[.posixPermissions] as? Int
        try await require(!fm.fileExists(atPath: outside.appendingPathComponent("heka").path) && outsideMode == 0o755
                          && fm.fileExists(atPath: plantedHome.appendingPathComponent(".heka").path),
                          "Preparing a home never creates or changes folders through links planted by the guest")
        print("PASS environment disk layout and persistence")
    }

    static func moveOut(home: URL, outside: URL) async throws {
        let fm = FileManager.default
        let canonicalHome = WorkspacePath.canonical(home)
        let staging = EnvironmentPathGuard.stagingDirectory(forHome: canonicalHome)
        let trash = outside.appendingPathComponent("trash", isDirectory: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let worktree = URL(fileURLWithPath: canonicalHome).appendingPathComponent(".heka/topic", isDirectory: true)
        try fm.createDirectory(at: worktree, withIntermediateDirectories: true)
        try EnvironmentPathGuard.moveOut(worktree.path, below: canonicalHome, staging: staging) { staged in
            try fm.moveItem(at: staged, to: trash.appendingPathComponent(staged.lastPathComponent))
        }
        try await require(!fm.fileExists(atPath: worktree.path) && fm.fileExists(atPath: trash.appendingPathComponent("topic").path)
                          && ((try? fm.contentsOfDirectory(atPath: staging)) ?? ["x"]).isEmpty,
                          "An environment folder is staged through host-only folders, then disposed of")
        try fm.createDirectory(at: worktree, withIntermediateDirectories: true)
        let failed = (try? EnvironmentPathGuard.moveOut(worktree.path, below: canonicalHome, staging: staging) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }) == nil
        try await require(failed && fm.fileExists(atPath: worktree.path), "A folder that can't be disposed of is put back")
        let victim = outside.appendingPathComponent("victim", isDirectory: true)
        try fm.createDirectory(at: victim.appendingPathComponent("topic", isDirectory: true), withIntermediateDirectories: true)
        try fm.removeItem(at: worktree.deletingLastPathComponent())
        try fm.createSymbolicLink(at: worktree.deletingLastPathComponent(), withDestinationURL: victim)
        let swapped = (try? EnvironmentPathGuard.moveOut(worktree.path, below: canonicalHome, staging: staging) { staged in
            try fm.moveItem(at: staged, to: trash.appendingPathComponent("swapped"))
        }) == nil
        try await require(swapped && fm.fileExists(atPath: victim.appendingPathComponent("topic").path),
                          "A folder swapped for a link to the Mac is never moved")
        try fm.removeItem(at: worktree.deletingLastPathComponent())
        print("PASS environment folders move out without following links")
    }

    @MainActor static func workspaces(in directory: URL) async throws {
        let suite = "heka-workspace-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = EnvironmentDisk.fileURL(in: directory)
        let store = EnvironmentStore(fileURL: file, defaults: defaults)
        let work = HekaWorkspace(name: "Work", symbol: .briefcase, tint: .green, environmentID: HekaEnvironment.mainID)
        let personal = HekaWorkspace(name: "Personal", environmentID: HekaEnvironment.mainID)
        let box = HekaEnvironment(containerNamed: "Box")
        let night = HekaWorkspace(name: "Night", environmentID: box.id)
        try store.add(work)
        try store.add(box)
        try store.add(personal)
        try store.add(night)
        try expect(store.workspaces.map(\.id) == [HekaEnvironment.mainID, work.id, box.id, personal.id, night.id],
                   "A container environment comes with its default workspace, and workspaces keep their order")
        try expect(store.executionID(of: work.id) == HekaEnvironment.mainID && store.executionID(of: night.id) == box.id
                    && store.executionID(of: box.id) == box.id, "A workspace executes in its environment")
        try expect(store.pathMap(for: work.id).isIdentity && store.home(for: work.id) == FileManager.default.homeDirectoryForCurrentUser
                    && !store.pathMap(for: night.id).isIdentity && store.home(for: night.id) == store.home(for: box.id),
                   "A workspace has the paths and home of its environment")
        try expect(fails { try store.add(HekaWorkspace(name: "WORK", environmentID: HekaEnvironment.mainID)) }
                    && fails { try store.add(HekaWorkspace(name: "  ", environmentID: HekaEnvironment.mainID)) }
                    && fails { try store.add(HekaWorkspace(name: "Orphan", environmentID: UUID())) },
                   "Workspace names are unique in their environment, never empty, and need an environment")
        try store.add(HekaWorkspace(name: "WORK", environmentID: box.id))
        let summaries = store.summaries
        try expect(summaries.map(\.id) == store.workspaces.map(\.id) && summaries[1].isLocal && !summaries[0].isLocal && !summaries[2].isLocal
                    && summaries[4].isContainer && !summaries[1].isContainer, "Summaries list the workspaces")

        var renamed = work
        renamed.name = "Job"
        try store.update(renamed)
        try expect(store.workspace(work.id)?.name == "Job" && fails { try store.update(HekaWorkspace(id: work.id, name: "Job", environmentID: box.id)) },
                   "A workspace can be renamed but never changes environment")
        var clashing = box
        clashing.name = "Night"
        try store.update(clashing)
        try expect(store.environment(box.id)?.name == "Night" && store.workspace(box.id)?.name == "Box",
                   "Renaming an environment never gives its main workspace a name already taken")
        try store.update(box)
        try store.move(personal.id, by: -2)
        try expect(store.workspaces.map(\.id).prefix(4) == [HekaEnvironment.mainID, personal.id, work.id, box.id], "A workspace moves up")
        try store.move(personal.id, by: 10)
        try expect(store.workspaces.last?.id == personal.id && fails { try store.move(UUID(), by: 1) },
                   "A move stops at the end and refuses an unknown workspace")

        store.activeWorkspaceID = personal.id
        try await store.flushPersistence()
        let reloaded = EnvironmentStore(fileURL: file, defaults: defaults)
        try expect(reloaded.environments == store.environments && reloaded.workspaces == store.workspaces && reloaded.activeWorkspaceID == personal.id,
                   "Workspaces, their order and the active one survive a relaunch")
        try expect(fails { try store.removeWorkspace(HekaEnvironment.mainID) } && fails { try store.removeWorkspace(box.id) },
                   "The default workspace of an environment can't be deleted")
        try store.removeWorkspace(personal.id)
        try expect(store.activeWorkspaceID == HekaEnvironment.mainID && store.workspace(personal.id) == nil, "Deleting the active workspace returns to its environment")
        try store.remove(box.id)
        try expect(store.workspaces.allSatisfy { $0.environmentID == HekaEnvironment.mainID } && store.workspace(night.id) == nil,
                   "Deleting an environment deletes its workspaces")

        try await store.flushPersistence()
        let original = try Data(contentsOf: file)
        var object = try JSONSerialization.jsonObject(with: original) as? [String: Any] ?? [:]
        var listed = object["environments"] as? [[String: Any]] ?? []
        listed.append(["id": UUID().uuidString, "name": "Far", "kind": ["type": "ssh"]])
        object["environments"] = listed
        let future = try JSONSerialization.data(withJSONObject: object)
        try future.write(to: file)
        let older = EnvironmentStore(fileURL: file, defaults: defaults)
        try expect(older.isReadOnly && older.loadError != nil && fails { try older.add(HekaWorkspace(name: "New", environmentID: HekaEnvironment.mainID)) },
                   "A file with a kind this version does not know opens read-only with an explanation")
        try await older.flushPersistence()
        try expect(try Data(contentsOf: file) == future, "A file with an unknown kind is never overwritten")
        print("PASS workspaces in the environment store")
    }

    @MainActor static func store(in directory: URL) async throws {
        let suite = "heka-environment-tests-\(UUID())"
        guard let defaults = UserDefaults(suiteName: suite) else { throw WorkspaceError(message: "FAIL: no defaults suite") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = EnvironmentDisk.fileURL(in: directory)
        let store = EnvironmentStore(fileURL: file, defaults: defaults)
        try expect(store.activeWorkspaceID == HekaEnvironment.mainID && store.allEnvironments.map(\.id) == [HekaEnvironment.mainID]
                    && !store.isReadOnly, "A new store has only This Mac, active")
        try expect(store.availability == nil && store.canCreateEnvironment, "A fresh install can create its first environment before availability is known")
        store.availability = .cliMissing
        try expect(!store.canCreateEnvironment, "A known missing requirement disables creation")
        store.availability = .ready
        try expect(store.canCreateEnvironment, "A ready system can create environments")
        store.availability = nil

        let work = HekaEnvironment(containerNamed: "Work")
        try store.add(work)
        try expect(store.allEnvironments.map(\.id) == [HekaEnvironment.mainID, work.id] && store.environment(work.id) == work
                    && store.environment(HekaEnvironment.mainID)?.isMain == true, "Main comes first, then the environments")
        try expect(fails { try store.add(HekaEnvironment(containerNamed: "work")) }, "Names are unique, ignoring case")
        try expect(fails { try store.add(HekaEnvironment(containerNamed: "  ")) }, "Names can't be empty")
        try expect(fails { try store.add(HekaEnvironment.main) } && fails { try store.update(HekaEnvironment.main) }, "This Mac can't be changed")
        var duplicate = HekaEnvironment(containerNamed: "School")
        duplicate.kind = work.kind
        try expect(fails { try store.add(duplicate) }, "Container names are unique")

        store.activeWorkspaceID = work.id
        try expect(defaults.string(forKey: EnvironmentStore.activeEnvironmentKey) == work.id.uuidString, "The active environment is saved")
        store.activeWorkspaceID = UUID()
        try expect(store.activeWorkspaceID == HekaEnvironment.mainID, "An unknown environment falls back to This Mac")
        store.activeWorkspaceID = work.id

        let map = store.pathMap(for: work.id)
        let home = WorkspacePath.canonical(EnvironmentDisk.home(for: work.id, in: directory))
        try expect(map.hostPath(forContainer: "/home/heka/Developer") == home + "/Developer" && store.pathMap(for: HekaEnvironment.mainID).isIdentity
                    && store.pathMap(for: UUID()) == .unreachable, "Path maps: home for environments, identity for This Mac, nothing for unknown ids")

        let volume = SharedVolume(name: "docs", hostPath: directory.path, access: [work.id: .readOnly, UUID(): .readWrite])
        try store.add(volume)
        try expect(store.sharedVolumes.first?.access == [work.id: .readOnly], "Access to unknown environments is dropped")
        try expect(store.pathMap(for: work.id).hostPath(forContainer: "/shared/docs") == WorkspacePath.canonical(directory), "Volumes join the path map")
        try expect(fails { try store.add(SharedVolume(name: "Docs", hostPath: "/tmp")) } && fails { try store.add(SharedVolume(name: "a/b", hostPath: "/tmp")) }
                    && fails { try store.add(SharedVolume(name: "comma", hostPath: "/a,b")) }, "Invalid or duplicate volumes are refused")
        try store.setAccess(.readWrite, to: volume.id, for: HekaEnvironment.mainID)
        try expect(store.sharedVolumes.first?.access == [work.id: .readOnly, HekaEnvironment.mainID: .readWrite], "Access can be granted to This Mac")

        store.states[work.id] = .running
        store.activeAgentCount = { $0 == work.id ? 3 : 0 }
        try expect(store.summaries.map(\.state) == [.running, .running] && store.summaries.map(\.activeAgents) == [0, 3]
                    && store.summaries.last?.isContainer == true, "Summaries carry state and active agents")
        try expect(store.state(of: UUID()) == .missing, "Unknown environments are missing")

        try await store.flushPersistence()
        let reopened = EnvironmentStore(fileURL: file, defaults: defaults)
        try expect(reopened.configuration == store.configuration && reopened.activeWorkspaceID == work.id, "The store reloads environments and the active one")

        try store.remove(work.id)
        try expect(store.activeWorkspaceID == HekaEnvironment.mainID && store.environment(work.id) == nil
                    && store.sharedVolumes.first?.access == [HekaEnvironment.mainID: .readWrite] && store.states[work.id] == nil,
                    "Removing the active environment falls back to This Mac and revokes its volume access")
        try store.removeSharedVolume(volume.id)
        try await store.flushPersistence()
        try expect(try EnvironmentDisk.load(from: file) == EnvironmentConfiguration() && !store.hasUnsavedChanges, "Removals are saved")

        let unreadable = directory.appendingPathComponent("broken", isDirectory: true)
        try FileManager.default.createDirectory(at: unreadable, withIntermediateDirectories: true)
        let brokenFile = EnvironmentDisk.fileURL(in: unreadable)
        try Data(#"{"version":9}"#.utf8).write(to: brokenFile)
        let recovering = EnvironmentStore(fileURL: brokenFile, defaults: defaults)
        try expect(recovering.isReadOnly && recovering.loadError != nil && fails { try recovering.add(HekaEnvironment(containerNamed: "X")) },
                    "A newer file puts the store in read-only mode")
        try expect(!recovering.canCreateEnvironment, "A read-only store can't create an environment")
        try await recovering.flushPersistence()
        try expect(try Data(contentsOf: brokenFile) == Data(#"{"version":9}"#.utf8), "A newer file is never overwritten")
        try EnvironmentDisk.save(EnvironmentConfiguration(environments: [work]), to: brokenFile)
        recovering.retryLoading()
        try expect(!recovering.isReadOnly && recovering.loadError == nil && recovering.environment(work.id) != nil, "Retrying loads the repaired file")
        print("PASS environment store")
    }

    @MainActor static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    @MainActor static func fails(_ operation: () throws -> Void) -> Bool {
        do {
            try operation()
            return false
        } catch { return true }
    }

    static func fakeEngine() async throws {
        let engine = FakeContainerEngine(images: [])
        try await require(try await !engine.imageExists("debian"), "No image at first")
        let progress = ProgressLog()
        try await engine.pull("debian", progress: { progress.append($0) })
        try await require(try await engine.imageExists("debian") && progress.value == ["Fetching image", "Unpacking", "Done"], "Pull adds the image and reports progress")
        try await engine.createNetwork("heka-1")
        try await engine.create(ContainerCreation(name: "heka-env-1", image: "debian", network: "heka-1"))
        try await require(try await engine.inspect("heka-env-1")?.isRunning == false && engine.container("heka-env-1") != nil, "Create leaves the container stopped")
        do {
            _ = try await engine.run(ContainerExec(container: "heka-env-1", command: ["true"]), timeout: 5)
            throw WorkspaceError(message: "FAIL: exec in a stopped container")
        } catch ContainerEngineError.commandFailed {}
        try await engine.start("heka-env-1")
        let started = try await engine.inspect("heka-env-1")
        try await require(started?.isRunning == true && started?.ipv4Address != nil, "Start runs the container and gives it an address")
        engine.script(["uname", "-s"], output: "Linux\n")
        engine.script(["false"], failure: .commandFailed(command: "exec", exitCode: 1, detail: "nope"))
        try await require(try await engine.run(ContainerExec(container: "heka-env-1", command: ["uname", "-s"]), timeout: 5) == Data("Linux\n".utf8),
                    "Scripted exec output")
        do {
            _ = try await engine.run(ContainerExec(container: "heka-env-1", command: ["false"]), timeout: 5)
            throw WorkspaceError(message: "FAIL: scripted failure ignored")
        } catch ContainerEngineError.commandFailed {}
        do {
            try await engine.delete("heka-env-1", force: false)
            throw WorkspaceError(message: "FAIL: deleted a running container")
        } catch ContainerEngineError.commandFailed {}
        try await engine.stop("heka-env-1", timeout: 5)
        try await engine.delete("heka-env-1", force: false)
        try await require(try await engine.list().isEmpty && engine.calls.contains(.start("heka-env-1")), "Delete removes the container and calls are recorded")
        engine.setServiceStatus(.stopped)
        do {
            _ = try await engine.list()
            throw WorkspaceError(message: "FAIL: listed with the service stopped")
        } catch ContainerEngineError.commandFailed {}
        print("PASS fake container engine")
    }

    static func cliEngine(in directory: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let log = directory.appendingPathComponent("calls.log")
        let fixtures = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("Tests/fixtures/container").path
        let script = directory.appendingPathComponent("container")
        try """
        #!/bin/sh
        printf '%s\\n' "$*" >> '\(log.path)'
        case "$*" in
          "system version --format json") echo "Error: Unknown option '--format'" >&2; exit 64 ;;
          "--version") cat '\(fixtures)/version.txt' ;;
          "system status --format json") echo "apiserver is not running and not registered with launchd" >&2; exit 1 ;;
          "list --all --format json") cat '\(fixtures)/ls.json' ;;
          "inspect heka-env-1a2b3c4d") cat '\(fixtures)/inspect.json' ;;
          "inspect heka-env-missing") echo "Error: container not found" >&2; exit 1 ;;
          "image inspect debian") echo '[]' ;;
          "image inspect missing") echo "Error: image not found" >&2; exit 1 ;;
          "image pull debian") printf 'Fetching\\r\\033[2KUnpacking\\n' >&2; printf 'Done' >&2 ;;
          "exec -e A=1 heka-env-1a2b3c4d printenv A") echo 1 ;;
          *) echo "unexpected: $*" >&2; exit 2 ;;
        esac
        """.write(to: script, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let engine = ContainerCLIEngine(executable: script)

        try await require(try await engine.version() == ContainerVersion(major: 1, minor: 7, patch: 1), "Version falls back to --version")
        try await require(try await engine.serviceStatus() == .stopped, "A failing status means the service is stopped")
        try await require(try await engine.list().map(\.name) == ["heka-env-1a2b3c4d", "heka-env-5e6f7a8b"], "list decodes the CLI output")
        let inspected = try await engine.inspect("heka-env-1a2b3c4d")
        let missingContainer = try await engine.inspect("heka-env-missing")
        try await require(inspected?.ipv4Address == "192.168.64.3" && missingContainer == nil, "inspect finds a container and returns nil for a missing one")
        let found = try await engine.imageExists("debian")
        let absent = try await !engine.imageExists("missing")
        try await require(found && absent, "imageExists follows the exit code")
        let progress = ProgressLog()
        try await engine.pull("debian", progress: { progress.append($0) })
        try await require(progress.value == ["Fetching", "Unpacking", "Done"], "Pull progress is split into clean lines, got \(progress.value)")
        let exec = ContainerExec(container: "heka-env-1a2b3c4d", command: ["printenv", "A"], environment: [.init(name: "A", value: "1")], interactive: true, tty: true)
        try await require(try await engine.run(exec, timeout: 5) == Data("1\n".utf8), "run is non-interactive and returns stdout")
        do {
            try await engine.start("heka-env-1a2b3c4d")
            throw WorkspaceError(message: "FAIL: unexpected command succeeded")
        } catch ContainerEngineError.commandFailed(let command, let exitCode, let detail) {
            try await require(command == "start heka-env-1a2b3c4d" && exitCode == 2 && detail.contains("unexpected"), "Failures carry the command, exit code and stderr")
        }
        let missing = ContainerCLIEngine(executable: directory.appendingPathComponent("absent"))
        do {
            _ = try await missing.list()
            throw WorkspaceError(message: "FAIL: missing executable ran")
        } catch ContainerEngineError.commandFailed(_, nil, _) {}
        let calls = try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
        try await require(calls.prefix(3) == ["system version --format json", "--version", "system status --format json"], "The CLI is called with argv, got \(calls)")
        print("PASS container CLI engine")
    }
}

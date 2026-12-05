import Foundation
import Synchronization

final class ContainerRuntimeLauncher: RuntimeLauncher {
    static let resolveMarker = "#HEKA-RUNTIME-RESOLVE"
    static let resolveScript = "printf '%s\\n' \"$1\"; command -v \"$2\"; printf '%s\\n' \"$1\"; printenv PATH"
    static let signalScript = """
    for entry in /proc/[0-9]*; do
      pid=${entry#/proc/}
      [ "$pid" = "$$" ] && continue
      if tr '\\000' '\\n' < "$entry/environ" 2>/dev/null | grep -qxF -e "$2=$3"; then kill -s "$1" "$pid" 2>/dev/null; fi
    done
    """
    static let livingScript = """
    for pid in "$@"; do
      [ -d "/proc/$pid" ] || continue
      if tr '\\000' '\\n' < "/proc/$pid/environ" 2>/dev/null | grep -qxF -e "$HEKA_SKIPPED"; then continue; fi
      printf '%s\\n' "$pid"
    done
    """
    let id: UUID
    let grace: Duration
    private let routing: EnvironmentRouting
    private let markers = Mutex<[ObjectIdentifier: String]>([:])

    init(environmentID: UUID, routing: EnvironmentRouting = .shared, grace: Duration = .seconds(2)) {
        id = environmentID
        self.routing = routing
        self.grace = grace
    }

    var environmentID: UUID? { id }

    var homeDirectory: URL { homes.home }

    private var homes: AgentHomes { AgentHomes.for(environmentID: id, routing: routing) }

    func resolve(_ name: String) async throws -> RuntimeExecutable {
        let target = try await runningTarget()
        let exec = target.exec(Self.resolveCommand(name, shell: target.spec.shell), workingDirectory: EnvironmentPathMap.containerHome,
                               environment: ContainerLaunch.runtimeVariables(spec: target.spec, marker: UUID().uuidString, searchPath: nil, adding: [:]))
        let data = (try? await target.engine.run(exec, timeout: 15)) ?? Data()
        let resolved = Self.parse(String(decoding: data, as: UTF8.self))
        guard let path = resolved.path else { throw ContainerRuntimeError.notInstalled(name, environment: target.environment.name) }
        return RuntimeExecutable(path: path, searchPath: resolved.searchPath)
    }

    func process(_ executable: RuntimeExecutable, arguments: [String], directory: String, environment: [String: String]) async throws -> RuntimeProcess {
        let target = try await runningTarget()
        let commandLine = try Self.commandLine(executable, arguments: arguments, directory: directory, environment: environment,
                                               marker: UUID().uuidString, target: target)
        let process = try RuntimeProcess(executable: RuntimeExecutable(path: target.engine.executable.path, searchPath: nil),
                                         arguments: commandLine.arguments, directory: "/")
        markers.withLock { $0[ObjectIdentifier(process)] = commandLine.marker }
        return process
    }

    func stop(_ process: RuntimeProcess) async {
        let marker = markers.withLock { $0.removeValue(forKey: ObjectIdentifier(process)) }
        await Task { await terminate(process, marker: marker) }.value
    }

    private func terminate(_ process: RuntimeProcess, marker: String?) async {
        process.closeInput()
        let deadline = ContinuousClock.now + grace
        while process.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        if let marker, let target = routing.target(for: id) {
            if process.isRunning {
                await Self.signal("TERM", marker: marker, in: target)
                try? await Task.sleep(for: .seconds(1))
            }
            await Self.signal("KILL", marker: marker, in: target)
        }
        await process.stop(grace: .milliseconds(500))
    }

    func livingProcesses(_ identifiers: [Int32], excluding process: RuntimeProcess?) async -> [Int32] {
        guard !identifiers.isEmpty, let target = routing.target(for: id) else { return [] }
        let skipped = process.flatMap { process in markers.withLock { $0[ObjectIdentifier(process)] } }
        let variables = [ContainerExec.Variable(name: "HEKA_SKIPPED", value: skipped.map { "\(ContainerLaunch.runtimeMarker)=\($0)" } ?? "-")]
        let exec = target.exec(["/bin/sh", "-c", Self.livingScript, "heka"] + identifiers.map(String.init), environment: variables)
        guard let data = try? await target.engine.run(exec, timeout: 10) else { return [] }
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { Int32($0) }
    }

    func agentPath(forHost path: String) -> String? {
        homes.pathMap.containerPath(forHost: path)
    }

    func hostPath(forAgent path: String) -> String? {
        homes.pathMap.hostPath(forContainer: path)
    }

    func confinedHostPath(_ path: String) -> String? {
        homes.pathMap.confinedHostPath(path)
    }

    func fileContents(atHostPath path: String, limit: Int) -> Data? {
        homes.pathMap.contents(of: path, limit: limit)
    }

    func configDirectory(_ variable: String, default relativePath: String, executable: RuntimeExecutable?) -> URL {
        let homes = homes
        if let value = routing.target(for: id)?.spec.variables[variable], value.hasPrefix("/"),
           let host = homes.pathMap.hostPath(forContainer: value) {
            return URL(fileURLWithPath: host, isDirectory: true)
        }
        return homes.home.appendingPathComponent(relativePath, isDirectory: true)
    }

    static func resolveCommand(_ name: String, shell: String) -> [String] {
        let invocation = LoginShell.running(resolveScript, arguments: ["heka", resolveMarker, name],
                                            shell: LoginShell.isPOSIX(shell) ? shell : ContainerLaunch.scriptRunner)
        return [invocation.executable] + invocation.arguments
    }

    static func commandLine(_ executable: RuntimeExecutable, arguments: [String], directory: String, environment: [String: String],
                            marker: String, target: EnvironmentTarget) throws -> (arguments: [String], marker: String) {
        guard let guestDirectory = target.pathMap.containerPath(forHost: directory) else {
            throw ContainerRuntimeError.outsideEnvironment(directory)
        }
        let translated = arguments.map { argument in
            argument.hasPrefix("/") ? target.pathMap.containerPath(forHost: argument) ?? argument : argument
        }
        let variables = environment.mapValues { value in value.hasPrefix("/") ? target.pathMap.containerPath(forHost: value) ?? value : value }
        let exec = target.exec([executable.path] + translated, workingDirectory: guestDirectory,
                               environment: ContainerLaunch.runtimeVariables(spec: target.spec, marker: marker, searchPath: executable.searchPath,
                                                                             adding: variables),
                               interactive: true)
        return (try target.engine.execArguments(exec), marker)
    }

    static func parse(_ output: String) -> (path: String?, searchPath: String?) {
        let sections = output.components(separatedBy: resolveMarker + "\n")
        guard sections.count >= 3 else { return (nil, nil) }
        let path = sections[1].split(whereSeparator: \.isNewline).map(String.init).last { $0.hasPrefix("/") }
        let searchPath = sections[2].split(whereSeparator: \.isNewline).last.map(String.init).flatMap { $0.hasPrefix("/") ? $0 : nil }
        return (path, searchPath)
    }

    static func signal(_ name: String, key: String = ContainerLaunch.runtimeMarker, marker: String, in target: EnvironmentTarget) async {
        let exec = target.exec(["/bin/sh", "-c", signalScript, "heka", name, key, marker])
        _ = try? await target.engine.run(exec, timeout: 5)
    }

    private func runningTarget() async throws -> EnvironmentTarget {
        for _ in 0..<50 where routing.target(for: id) == nil { try await Task.sleep(for: .milliseconds(100)) }
        try await routing.ensureRunning(id)
        guard let target = routing.target(for: id) else {
            throw EnvironmentRoutingError.unavailable(id.uuidString)
        }
        return target
    }
}

enum ContainerRuntimeError: LocalizedError, Equatable {
    case notInstalled(String, environment: String)
    case outsideEnvironment(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled(let name, let environment):
            String(localized: "\(name) isn’t installed in the environment “\(environment)”, or isn’t in its PATH.")
        case .outsideEnvironment(let path):
            String(localized: "\(path) isn’t visible inside the environment.")
        }
    }
}

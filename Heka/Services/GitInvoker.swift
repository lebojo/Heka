import Foundation
import Synchronization

enum GitInvokerError: LocalizedError, Equatable {
    case environmentStopped(String)

    var errorDescription: String? {
        switch self {
        case .environmentStopped(let name): String(localized: "Start \(name) to see its Git status.")
        }
    }
}

enum GitInvoker {
    static let git = URL(fileURLWithPath: "/usr/bin/git")

    private static let currentRouting = Mutex(EnvironmentRouting.shared)

    static var routing: EnvironmentRouting { currentRouting.withLock { $0 } }

    static func useRouting(_ routing: EnvironmentRouting) {
        currentRouting.withLock { $0 = routing }
    }

    static func read(_ arguments: [String], at path: String, timeout: TimeInterval = 20, limit: Int = 2_097_152,
                     overflow: CommandRunner.OutputOverflow = .stop, gitConfiguration: [String: String] = [:]) async throws -> Data {
        try await read(git, arguments, at: path, timeout: timeout, limit: limit, overflow: overflow, gitConfiguration: gitConfiguration)
    }

    static func readOutput(_ arguments: [String], at path: String, timeout: TimeInterval = 20, limit: Int = 2_097_152,
                           overflow: CommandRunner.OutputOverflow = .stop,
                           gitConfiguration: [String: String] = [:]) async throws -> CommandRunner.Output {
        try await readOutput(git, arguments, at: path, timeout: timeout, limit: limit, overflow: overflow, gitConfiguration: gitConfiguration)
    }

    static func run(_ arguments: [String], at path: String, timeout: TimeInterval, limit: Int, readOnly: Bool,
                    overflow: CommandRunner.OutputOverflow = .stop, gitConfiguration: [String: String] = [:]) async throws -> Data {
        try await run(git, arguments, at: path, timeout: timeout, limit: limit, readOnly: readOnly, overflow: overflow,
                      gitConfiguration: gitConfiguration)
    }

    static func output(_ arguments: [String], at path: String, timeout: TimeInterval, limit: Int, readOnly: Bool,
                       overflow: CommandRunner.OutputOverflow = .stop, gitConfiguration: [String: String] = [:],
                       observingErrors errorObserver: (@Sendable (Data) -> Void)? = nil) async throws -> CommandRunner.Output {
        try await output(git, arguments, at: path, timeout: timeout, limit: limit, readOnly: readOnly, overflow: overflow,
                         gitConfiguration: gitConfiguration, observingErrors: errorObserver)
    }

    static func read(_ executable: URL, _ arguments: [String], at path: String, timeout: TimeInterval = 20,
                     limit: Int = 2_097_152, overflow: CommandRunner.OutputOverflow = .stop,
                     gitConfiguration: [String: String] = [:]) async throws -> Data {
        try await output(executable, arguments, at: path, timeout: timeout, limit: limit, readOnly: true, overflow: overflow,
                         gitConfiguration: gitConfiguration).data
    }

    static func readOutput(_ executable: URL, _ arguments: [String], at path: String, timeout: TimeInterval = 20,
                           limit: Int = 2_097_152, overflow: CommandRunner.OutputOverflow = .stop,
                           gitConfiguration: [String: String] = [:]) async throws -> CommandRunner.Output {
        try await output(executable, arguments, at: path, timeout: timeout, limit: limit, readOnly: true, overflow: overflow,
                         gitConfiguration: gitConfiguration)
    }

    static func run(_ executable: URL, _ arguments: [String], at path: String, timeout: TimeInterval, limit: Int,
                    readOnly: Bool, overflow: CommandRunner.OutputOverflow = .stop,
                    gitConfiguration: [String: String] = [:]) async throws -> Data {
        try await output(executable, arguments, at: path, timeout: timeout, limit: limit, readOnly: readOnly, overflow: overflow,
                         gitConfiguration: gitConfiguration).data
    }

    static func output(_ executable: URL, _ arguments: [String], at path: String, timeout: TimeInterval, limit: Int,
                       readOnly: Bool, overflow: CommandRunner.OutputOverflow = .stop, gitConfiguration: [String: String] = [:],
                       observingErrors errorObserver: (@Sendable (Data) -> Void)? = nil) async throws -> CommandRunner.Output {
        let routing = routing
        let id: UUID
        switch routing.placement(ofHostPath: path) {
        case .host:
            return try await CommandRunner.output(executable, arguments, at: path, timeout: timeout, limit: limit, readOnly: readOnly,
                                                  overflow: overflow, gitConfiguration: gitConfiguration,
                                                  observingErrors: errorObserver ?? { _ in })
        case .unroutable: throw EnvironmentRoutingError.unavailable(path)
        case .environment(let environment): id = environment
        }
        guard let target = routing.target(for: id) else { throw EnvironmentRoutingError.unavailable(id.uuidString) }
        guard let containerPath = target.pathMap.containerPath(forHost: path) else {
            throw ReadCommandError(message: String(localized: "This folder isn’t reachable from inside the environment."))
        }
        if !readOnly { try await routing.ensureRunning(id) }
        let exec = target.exec([executable.lastPathComponent] + arguments, workingDirectory: containerPath,
                               environment: variables(readOnly: readOnly, gitConfiguration: gitConfiguration))
        do {
            if let errorObserver {
                return try await CommandRunner.output(target.engine.executable, try target.engine.execArguments(exec), at: "/",
                                                      timeout: timeout, limit: limit, readOnly: false, overflow: overflow,
                                                      observingErrors: errorObserver)
            }
            return try limited(try await target.engine.run(exec, timeout: timeout), limit: limit, overflow: overflow)
        } catch let error as ContainerEngineError {
            if Task.isCancelled { throw CancellationError() }
            throw await failure(error, in: target, readOnly: readOnly)
        }
    }

    static func executable(named name: String, at path: String, override: URL? = nil) -> URL? {
        if let override { return override }
        return routing.isEnvironmentPath(path) ? URL(fileURLWithPath: "/usr/bin/" + name) : ReadCommand.executable(name)
    }

    static func prepare(at path: String) async throws {
        let routing = routing
        switch routing.placement(ofHostPath: path) {
        case .host: return
        case .unroutable: throw EnvironmentRoutingError.unavailable(path)
        case .environment(let id): try await routing.ensureRunning(id)
        }
    }

    static func isInEnvironment(_ path: String) -> Bool {
        routing.isEnvironmentPath(path)
    }

    static func pathMap(near path: String) -> EnvironmentPathMap? {
        let routing = routing
        guard case .environment(let id) = routing.placement(ofHostPath: path) else { return nil }
        return pathMap(of: id, near: path, in: routing)
    }

    private static func pathMap(of id: UUID, near path: String, in routing: EnvironmentRouting) -> EnvironmentPathMap {
        if let target = routing.target(for: id) { return target.pathMap }
        return EnvironmentPathMap(hostHome: home(of: id, in: path) ?? routing.canonicalHome(of: id))
    }

    struct Translation: Sendable {
        let map: EnvironmentPathMap?

        func containerPath(forHost path: String) -> String? {
            translated(path) { $0.containerPath(forHost: $1) }
        }

        func hostPath(forContainer path: String) -> String? {
            translated(path) { $0.hostPath(forContainer: $1) }
        }

        func confined(_ path: String) -> String? {
            guard let map else { return path }
            return map.confinedHostPath(path)
        }

        private func translated(_ path: String, with translation: (EnvironmentPathMap, String) -> String?) -> String? {
            guard let map else { return path }
            guard let converted = translation(map, path) else { return nil }
            return path.hasSuffix("/") && converted != "/" ? converted + "/" : converted
        }
    }

    static func translation(near project: String) -> Translation? {
        let routing = routing
        switch routing.placement(ofHostPath: project) {
        case .host: return Translation(map: nil)
        case .unroutable: return nil
        case .environment(let id): return Translation(map: pathMap(of: id, near: project, in: routing))
        }
    }

    static func containerPath(forHost path: String, near project: String) -> String? {
        translation(near: project)?.containerPath(forHost: path)
    }

    static func hostPath(forContainer path: String, near project: String) -> String? {
        translation(near: project)?.hostPath(forContainer: path)
    }

    static func confinedPath(_ path: String, near project: String) -> String? {
        translation(near: project)?.confined(path)
    }

    static func worktreesDirectory(forProjectAt path: String, default directory: URL) -> URL {
        guard let home = pathMap(near: path)?.containerHomeHostPath else { return directory }
        return URL(fileURLWithPath: home).appendingPathComponent(".heka", isDirectory: true)
    }

    private static func home(of id: UUID, in path: String) -> String? {
        let components = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard let index = components.firstIndex(where: { UUID(uuidString: $0) == id }), components.count > index + 1,
              components[index + 1] == "home" else { return nil }
        return NSString.path(withComponents: Array(components[...(index + 1)]))
    }

    private static func variables(readOnly: Bool, gitConfiguration: [String: String]) -> [ContainerExec.Variable] {
        CommandRunner.environment(readOnly: readOnly, gitConfiguration: gitConfiguration, base: [:])
            .sorted { $0.key < $1.key }
            .map { ContainerExec.Variable(name: $0.key, value: $0.value) }
    }

    private static func limited(_ data: Data, limit: Int, overflow: CommandRunner.OutputOverflow) throws -> CommandRunner.Output {
        guard data.count <= limit || overflow != .stop else {
            throw ReadCommandError(message: String(localized: "The output exceeds the display limit. Open this content in your editor."))
        }
        return CommandRunner.Output(data: Data(data.prefix(limit)), isTruncated: data.count > limit)
    }

    private static func failure(_ error: ContainerEngineError, in target: EnvironmentTarget, readOnly: Bool) async -> Error {
        guard case .commandFailed(_, let exitCode, let detail) = error else { return error }
        if readOnly {
            let summary = try? await target.engine.inspect(target.containerName)
            if summary?.isRunning != true { return GitInvokerError.environmentStopped(target.environment.name) }
        }
        let message = String(detail.suffix(ContainerEngineError.detailLimit)).trimmingCharacters(in: .whitespacesAndNewlines)
        let status = exitCode.map(CommandRunner.ExitStatus.exited)
        if message.isEmpty, let status { return ReadCommandError(message: status.failureMessage, status: status) }
        return ReadCommandError(message: message, status: status)
    }
}

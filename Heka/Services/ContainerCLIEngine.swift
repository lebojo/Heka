import Foundation
import os

struct ContainerCLIEngine: ContainerEngine {
    static let defaultExecutable = URL(fileURLWithPath: "/usr/local/bin/container")
    static let commandTimeout: TimeInterval = 30
    static let lifecycleTimeout: TimeInterval = 120
    static let pullTimeout: TimeInterval = 3_600
    static let outputLimit = 8_388_608

    let executable: URL

    static func locate() -> URL? {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["HEKA_CONTAINER_CLI"], FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        #endif
        if let found = ReadCommand.executable("container") { return found }
        return FileManager.default.isExecutableFile(atPath: defaultExecutable.path) ? defaultExecutable : nil
    }

    func version() async throws -> ContainerVersion {
        do {
            return try ContainerJSON.version(from: try await output(ContainerArguments.systemVersion))
        } catch let error as ContainerEngineError {
            let text = String(decoding: try await output(ContainerArguments.cliVersion), as: UTF8.self)
            guard let version = ContainerVersion(text) else { throw error }
            return version
        }
    }

    func serviceStatus() async throws -> ContainerServiceStatus {
        do {
            return ContainerJSON.serviceStatus(from: try await output(ContainerArguments.systemStatus))
        } catch ContainerEngineError.commandFailed(_, .some, let detail) {
            guard Self.rejectsOption(detail) else { return .stopped }
            do {
                _ = try await output(ContainerArguments.plainSystemStatus)
                return .running
            } catch ContainerEngineError.commandFailed(_, .some, _) {
                return .stopped
            }
        }
    }

    func list() async throws -> [ContainerSummary] {
        try ContainerJSON.containers(from: try await output(ContainerArguments.list))
    }

    func inspect(_ name: String) async throws -> ContainerSummary? {
        let arguments = try ContainerArguments.inspect(name)
        do {
            let containers = try ContainerJSON.containers(from: try await output(arguments), command: "inspect")
            return containers.first { $0.name == name } ?? containers.first
        } catch ContainerEngineError.commandFailed(_, .some, _) {
            return try await list().first { $0.name == name }
        }
    }

    func imageExists(_ reference: String) async throws -> Bool {
        do {
            _ = try await output(try ContainerArguments.imageInspect(reference))
            return true
        } catch ContainerEngineError.commandFailed(_, .some, _) {
            return false
        }
    }

    func pull(_ reference: String, progress: @escaping @Sendable (String) -> Void) async throws {
        let lines = ContainerProgressLines(report: progress)
        _ = try await output(try ContainerArguments.pull(reference), timeout: Self.pullTimeout, overflow: .discard) { lines.append($0) }
        lines.flush()
    }

    func create(_ creation: ContainerCreation) async throws {
        _ = try await output(try ContainerArguments.create(creation), timeout: Self.lifecycleTimeout)
    }

    func start(_ name: String) async throws {
        _ = try await output(try ContainerArguments.start(name), timeout: Self.lifecycleTimeout)
    }

    func stop(_ name: String, timeout: TimeInterval) async throws {
        _ = try await output(try ContainerArguments.stop(name, timeout: timeout), timeout: timeout + Self.commandTimeout)
    }

    func delete(_ name: String, force: Bool) async throws {
        _ = try await output(try ContainerArguments.delete(name, force: force), timeout: Self.lifecycleTimeout)
    }

    func run(_ exec: ContainerExec, timeout: TimeInterval) async throws -> Data {
        var exec = exec
        exec.interactive = false
        exec.tty = false
        return try await output(try ContainerArguments.exec(exec), timeout: timeout)
    }

    func run(_ exec: ContainerExec, timeout: TimeInterval, limit: Int, overflow: CommandRunner.OutputOverflow) async throws -> CommandRunner.Output {
        var exec = exec
        exec.interactive = false
        exec.tty = false
        return try await commandOutput(try ContainerArguments.exec(exec), timeout: timeout, limit: limit, overflow: overflow)
    }

    func createNetwork(_ name: String) async throws {
        _ = try await output(try ContainerArguments.createNetwork(name))
    }

    func deleteNetwork(_ name: String) async throws {
        _ = try await output(try ContainerArguments.deleteNetwork(name))
    }

    static func commandName(_ arguments: [String]) -> String {
        arguments.prefix { !$0.hasPrefix("-") }.prefix(2).joined(separator: " ")
    }

    static func rejectsOption(_ detail: String) -> Bool {
        let lowered = detail.lowercased()
        return lowered.contains("unknown option") || lowered.contains("unexpected argument") || lowered.contains("--format")
    }

    private func output(_ arguments: [String], timeout: TimeInterval = Self.commandTimeout,
                        overflow: CommandRunner.OutputOverflow = .stop,
                        observingErrors observer: @escaping @Sendable (Data) -> Void = { _ in }) async throws -> Data {
        try await commandOutput(arguments, timeout: timeout, limit: Self.outputLimit, overflow: overflow, observingErrors: observer).data
    }

    private func commandOutput(_ arguments: [String], timeout: TimeInterval, limit: Int, overflow: CommandRunner.OutputOverflow,
                               observingErrors observer: @escaping @Sendable (Data) -> Void = { _ in }) async throws -> CommandRunner.Output {
        do {
            return try await CommandRunner.output(executable, arguments, at: "/", timeout: timeout, limit: limit,
                                                  readOnly: false, overflow: overflow, observingErrors: observer)
        } catch let error as ReadCommandError {
            throw ContainerEngineError.commandFailed(command: Self.commandName(arguments), exitCode: error.status?.exitCode, detail: error.message)
        } catch let error as POSIXError {
            throw ContainerEngineError.commandFailed(command: Self.commandName(arguments), exitCode: nil, detail: error.localizedDescription)
        }
    }
}

final class ContainerProgressLines: Sendable {
    private let pending = OSAllocatedUnfairLock(initialState: Data())
    private let report: @Sendable (String) -> Void

    init(report: @escaping @Sendable (String) -> Void) { self.report = report }

    func append(_ data: Data) {
        let complete = pending.withLock { buffer -> [String] in
            buffer.append(data)
            var parts = buffer.split(omittingEmptySubsequences: false) { $0 == 0x0A || $0 == 0x0D }
            buffer = parts.popLast().map { Data($0) } ?? Data()
            return parts.map { String(decoding: $0, as: UTF8.self) }
        }
        complete.compactMap(Self.cleaned).forEach(report)
    }

    func flush() {
        let rest = pending.withLock { buffer -> String in
            defer { buffer = Data() }
            return String(decoding: buffer, as: UTF8.self)
        }
        Self.cleaned(rest).map(report)
    }

    private static func cleaned(_ line: String) -> String? {
        let text = line.replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}

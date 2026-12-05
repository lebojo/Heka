import Foundation
import os

struct RuntimeExecutable: Equatable, Sendable {
    let path: String
    let searchPath: String?

    private static let cache = OSAllocatedUnfairLock<[String: RuntimeExecutable]>(initialState: [:])
    private static let shared = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    static func share(_ environment: [String: String]) {
        shared.withLock { $0 = environment }
    }

    static func resolve(_ name: String) async throws -> RuntimeExecutable {
        if let cached = cache.withLock({ $0[name] }), FileManager.default.isExecutableFile(atPath: cached.path) { return cached }
        let marker = "HEKA-\(UUID().uuidString)"
        let script = "printf '%s\\n' \"$1\"; command -v \"$2\"; printf '%s\\n' \"$1\"; printenv PATH"
        let probe = LoginShell.running(script, arguments: ["heka", marker, name])
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let data = (try? await CommandRunner.run(URL(fileURLWithPath: probe.executable), probe.arguments,
                                                 at: home, timeout: 15, limit: 262_144, readOnly: true)) ?? Data()
        let resolved = parse(String(decoding: data, as: UTF8.self), marker: marker)
        guard let executable = resolved.path ?? fallback(for: name) else { throw AgentRuntimeError.executableNotFound(name) }
        let result = RuntimeExecutable(path: executable, searchPath: resolved.searchPath)
        cache.withLock { $0[name] = result }
        return result
    }

    static func parse(_ output: String, marker: String) -> (path: String?, searchPath: String?) {
        let sections = output.components(separatedBy: marker + "\n")
        guard sections.count >= 3 else { return (nil, nil) }
        let path = sections[1].split(whereSeparator: \.isNewline).map(String.init).last { $0.hasPrefix("/") }
        let searchPath = sections[2].split(whereSeparator: \.isNewline).last.map(String.init)
        return (path.flatMap { FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }, searchPath)
    }

    private static func fallback(for name: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin", "\(home)/.\(name)/bin", "/opt/homebrew/bin", "/usr/local/bin"]
            .map { "\($0)/\(name)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func environment(adding extra: [String: String] = [:]) -> [String: String] {
        var environment = LoginShell.terminalEnvironment(inheriting: ProcessInfo.processInfo.environment)
        environment["PATH"] = LoginShell.combinedPath(environment["PATH"], adding: searchPath)
        environment["NO_COLOR"] = "1"
        var heka = Self.shared.withLock { $0 }
        if let path = heka.removeValue(forKey: "PATH") {
            environment["PATH"] = [path, environment["PATH"]].compactMap { $0 }.joined(separator: ":")
        }
        return environment.merging(heka) { $1 }.merging(extra) { $1 }
    }
}

final class RuntimeProcess: @unchecked Sendable {
    struct Termination: Equatable, Sendable {
        let status: Int32
        let diagnostic: String
    }

    let output: AsyncStream<Data>
    private let process: Process
    private let input: FileHandle
    private let errors = OSAllocatedUnfairLock(initialState: Data())
    private let writes = OSAllocatedUnfairLock(initialState: ())
    private let ended = OSAllocatedUnfairLock<Termination?>(initialState: nil)
    private static let diagnosticSize = 8_192

    init(executable: RuntimeExecutable, arguments: [String], directory: String, environment: [String: String] = [:]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable.path)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory)
        process.environment = executable.environment(adding: environment)
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        let (output, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .unbounded)
        self.output = output
        self.process = process
        input = stdin.fileHandleForWriting
        let errors = self.errors, ended = self.ended
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else {
                continuation.yield(data)
            }
        }
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            errors.withLock { buffer in
                buffer.append(data)
                if buffer.count > Self.diagnosticSize { buffer = Data(buffer.suffix(Self.diagnosticSize)) }
            }
        }
        process.terminationHandler = { finished in
            let diagnostic = String(decoding: errors.withLock { $0 }, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            ended.withLock { $0 = Termination(status: finished.terminationStatus, diagnostic: diagnostic) }
        }
        signal(SIGPIPE, SIG_IGN)
        try process.run()
    }

    var processIdentifier: Int32 { process.processIdentifier }

    var termination: Termination? { ended.withLock { $0 } }

    var isRunning: Bool { process.isRunning }

    func write(_ data: Data) throws {
        guard process.isRunning else { throw AgentRuntimeError.exited(termination?.diagnostic) }
        try writes.withLock { try input.write(contentsOf: data) }
    }

    func closeInput() {
        try? input.close()
    }

    func interrupt() {
        if process.isRunning { process.interrupt() }
    }

    func stop(grace: Duration = .seconds(2)) async {
        guard process.isRunning else { return }
        await Task { await terminate(grace: grace) }.value
    }

    private func terminate(grace: Duration) async {
        closeInput()
        process.interrupt()
        let deadline = ContinuousClock.now + grace
        while process.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        if process.isRunning { process.terminate() }
        try? await Task.sleep(for: .milliseconds(200))
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
}

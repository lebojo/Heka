import Foundation
import Darwin

struct ReadCommandError: LocalizedError {
    let message: String
    var status: CommandRunner.ExitStatus? = nil
    var errorDescription: String? { message }
}

enum ReadCommand {
    static var searchPath: String { searchDirectories.joined(separator: ":") }

    private static var searchDirectories: [String] {
        let inherited = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let common = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", NSHomeDirectory() + "/.local/bin"]
        return inherited + common.filter { !inherited.contains($0) }
    }

    static func executable(_ name: String) -> URL? {
        searchDirectories.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func run(_ executable: URL, _ arguments: [String], at path: String,
                    timeout: TimeInterval = 20, limit: Int = 2_097_152, gitConfiguration: [String: String] = [:]) async throws -> Data {
        try await output(executable, arguments, at: path, timeout: timeout, limit: limit, gitConfiguration: gitConfiguration).data
    }

    static func output(_ executable: URL, _ arguments: [String], at path: String,
                       timeout: TimeInterval = 20, limit: Int = 2_097_152, overflow: CommandRunner.OutputOverflow = .stop,
                       gitConfiguration: [String: String] = [:]) async throws -> CommandRunner.Output {
        try await CommandRunner.output(executable, arguments, at: path, timeout: timeout, limit: limit, readOnly: true,
                                       overflow: overflow, gitConfiguration: gitConfiguration)
    }
}

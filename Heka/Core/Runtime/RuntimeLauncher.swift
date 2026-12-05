import Foundation

protocol RuntimeLauncher: Sendable {
    var environmentID: UUID? { get }
    var homeDirectory: URL { get }

    func resolve(_ name: String) async throws -> RuntimeExecutable
    func process(_ executable: RuntimeExecutable, arguments: [String], directory: String, environment: [String: String]) async throws -> RuntimeProcess
    func stop(_ process: RuntimeProcess) async
    func livingProcesses(_ identifiers: [Int32], excluding process: RuntimeProcess?) async -> [Int32]
    func agentPath(forHost path: String) -> String?
    func hostPath(forAgent path: String) -> String?
    func confinedHostPath(_ path: String) -> String?
    func configDirectory(_ variable: String, default relativePath: String, executable: RuntimeExecutable?) -> URL
    func fileContents(atHostPath path: String, limit: Int) -> Data?
}

struct HostRuntimeLauncher: RuntimeLauncher {
    var environmentID: UUID? { nil }

    var homeDirectory: URL { FileManager.default.homeDirectoryForCurrentUser }

    func resolve(_ name: String) async throws -> RuntimeExecutable {
        try await RuntimeExecutable.resolve(name)
    }

    func process(_ executable: RuntimeExecutable, arguments: [String], directory: String, environment: [String: String]) async throws -> RuntimeProcess {
        try RuntimeProcess(executable: executable, arguments: arguments, directory: directory, environment: environment)
    }

    func stop(_ process: RuntimeProcess) async {
        await process.stop()
    }

    func livingProcesses(_ identifiers: [Int32], excluding process: RuntimeProcess?) async -> [Int32] {
        identifiers.filter { $0 != process?.processIdentifier && Self.isAlive($0) }
    }

    func agentPath(forHost path: String) -> String? { path }

    func hostPath(forAgent path: String) -> String? { path }

    func confinedHostPath(_ path: String) -> String? { path }

    func fileContents(atHostPath path: String, limit: Int) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    func configDirectory(_ variable: String, default relativePath: String, executable: RuntimeExecutable?) -> URL {
        if let custom = executable?.environment()[variable], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return homeDirectory.appendingPathComponent(relativePath)
    }

    static func isAlive(_ pid: Int32) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }
}

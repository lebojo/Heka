#if os(macOS)
import Foundation

struct LanguageServerConnection: Sendable {
    let rpc: RuntimeRPC
    let processIdentifier: Int32
    let diagnostic: @Sendable () -> String
    let stop: @Sendable () async -> Void
}

enum LanguageServerLaunchError: Error, Equatable {
    case missing
}

protocol LanguageServerLaunching: Sendable {
    func launch(_ spec: LanguageServerSpec, root: URL) async throws -> LanguageServerConnection
}

struct ProcessLanguageServerLauncher: LanguageServerLaunching {
    func launch(_ spec: LanguageServerSpec, root: URL) async throws -> LanguageServerConnection {
        for candidate in spec.candidates {
            guard let executable = await resolve(candidate) else { continue }
            let arguments = candidate.viaXcrun ? [candidate.executable] + candidate.arguments : candidate.arguments
            LanguageServerRegistry.reapOrphansOnce()
            let process = try RuntimeProcess(executable: executable, arguments: arguments, directory: root.path)
            let pid = process.processIdentifier
            LanguageServerRegistry.register(pid)
            let rpc = RuntimeRPC(process: process, framing: .contentLength, versionField: true)
            return LanguageServerConnection(rpc: rpc, processIdentifier: process.processIdentifier,
                                            diagnostic: { process.termination?.diagnostic ?? "" },
                                            stop: {
                                                await process.stop()
                                                LanguageServerRegistry.unregister(pid)
                                            })
        }
        throw LanguageServerLaunchError.missing
    }

    private func resolve(_ candidate: LanguageServerSpec.Candidate) async -> RuntimeExecutable? {
        guard candidate.viaXcrun else { return try? await RuntimeExecutable.resolve(candidate.executable) }
        let xcrun = RuntimeExecutable(path: "/usr/bin/xcrun", searchPath: nil)
        let found = try? await CommandRunner.run(URL(fileURLWithPath: xcrun.path), ["--find", candidate.executable],
                                                 at: FileManager.default.homeDirectoryForCurrentUser.path, timeout: 15, limit: 4_096, readOnly: true)
        guard let found, !found.isEmpty else { return nil }
        return xcrun
    }
}
#endif

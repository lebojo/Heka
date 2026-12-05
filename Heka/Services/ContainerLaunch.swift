import Darwin
import Foundation

enum ContainerLaunch {
    struct Marker: Equatable, Sendable {
        let key: String
        let value: String
        var launch: String? = nil
    }

    struct Terminal: Equatable, Sendable {
        var hostDirectory: String
        var command: [String] = []
        var keepsShell = false
        var terminalID: UUID
        var projectID: UUID? = nil
        var worktreeID: UUID? = nil
        var launchID = UUID()

        var isFloating: Bool { projectID == nil }

        var marker: Marker {
            Marker(key: isFloating ? ContainerLaunch.floatingMarker : ContainerLaunch.terminalMarker, value: terminalID.uuidString,
                   launch: launchID.uuidString)
        }
    }

    static let instanceDirectory = "/opt/heka"
    static let cli = instanceDirectory + "/bin/heka"
    static let searchPath = [instanceDirectory + "/bin", EnvironmentPathMap.containerHome + "/.local/bin",
                             "/usr/local/sbin", "/usr/local/bin", "/usr/sbin", "/usr/bin", "/sbin", "/bin"].joined(separator: ":")
    static let terminalMarker = "HEKA_TERMINAL_ID"
    static let floatingMarker = "HEKA_FLOATING_ID"
    static let runtimeMarker = "HEKA_RUNTIME_ID"
    static let launchMarker = "HEKA_LAUNCH_ID"
    static let scriptRunner = "/bin/sh"
    private static let reservedVariables: Set<String> = ["HOME", "USER", "LOGNAME", "TERM", "COLORTERM", "TERM_PROGRAM"]

    static func invocation(_ terminal: Terminal, target: EnvironmentTarget) throws -> LoginShell.Invocation {
        let exec = try exec(terminal, spec: target.spec, pathMap: target.pathMap)
        return LoginShell.Invocation(executable: target.engine.executable.path, arguments: try target.engine.execArguments(exec))
    }

    static func exec(_ terminal: Terminal, spec: ContainerSpec, pathMap: EnvironmentPathMap) throws -> ContainerExec {
        ContainerExec(container: spec.containerName, command: guestCommand(running: terminal.command, keepingShell: terminal.keepsShell, shell: spec.shell),
                      user: ContainerSpec.user, workingDirectory: guestDirectory(for: terminal.hostDirectory, pathMap: pathMap),
                      environment: variables(for: terminal, spec: spec), interactive: true, tty: true)
    }

    static func guestDirectory(for hostDirectory: String, pathMap: EnvironmentPathMap) -> String {
        pathMap.containerPath(forHost: hostDirectory) ?? EnvironmentPathMap.containerHome
    }

    static func guestCommand(running command: [String], keepingShell: Bool, shell: String) -> [String] {
        let invocation = LoginShell.session(running: command, keepingShell: keepingShell, shell: shell)
        let runner = command.isEmpty || LoginShell.isPOSIX(shell) ? invocation.executable : scriptRunner
        return [runner] + invocation.arguments
    }

    static func variables(for terminal: Terminal, spec: ContainerSpec) -> [ContainerExec.Variable] {
        var fixed: [(String, String)] = [
            ("HOME", EnvironmentPathMap.containerHome), ("USER", ContainerSpec.user), ("LOGNAME", ContainerSpec.user), ("SHELL", spec.shell),
            ("TERM", "xterm-256color"), ("COLORTERM", "truecolor"), ("TERM_PROGRAM", "Heka"), ("LANG", "C.UTF-8")
        ]
        if let projectID = terminal.projectID { fixed.append(("HEKA_PROJECT_ID", projectID.uuidString)) }
        if let worktreeID = terminal.worktreeID { fixed.append(("HEKA_WORKTREE_ID", worktreeID.uuidString)) }
        fixed.append((terminal.marker.key, terminal.marker.value))
        fixed.append((launchMarker, terminal.launchID.uuidString))
        fixed += [("HEKA_INSTANCE", instanceDirectory), ("HEKA_CLI", cli), ("PATH", searchPath)]
        return merged(fixed, custom: customVariables(of: spec))
    }

    static func runtimeVariables(spec: ContainerSpec, marker: String, searchPath loginPath: String?, adding extra: [String: String]) -> [ContainerExec.Variable] {
        let path = LoginShell.combinedPath(searchPath, adding: loginPath) ?? searchPath
        let fixed: [(String, String)] = [
            ("HOME", EnvironmentPathMap.containerHome), ("USER", ContainerSpec.user), ("LOGNAME", ContainerSpec.user), ("SHELL", spec.shell),
            ("LANG", "C.UTF-8"), ("NO_COLOR", "1"), (runtimeMarker, marker),
            ("HEKA_INSTANCE", instanceDirectory), ("HEKA_CLI", cli), ("PATH", path)
        ]
        let custom = customVariables(of: spec).filter { extra[$0.key] == nil }
        let provider = extra.sorted { $0.key < $1.key }.filter { name, value in
            ContainerArguments.isValidVariableName(name) && !value.contains("\0") && !reservedVariables.contains(name) && !name.hasPrefix("HEKA_")
        }
        return merged(fixed, custom: custom + provider)
    }

    private static func customVariables(of spec: ContainerSpec) -> [(key: String, value: String)] {
        spec.variables.sorted { $0.key < $1.key }.filter { name, value in
            ContainerArguments.isValidVariableName(name) && !value.contains("\0") && !reservedVariables.contains(name) && !name.hasPrefix("HEKA_")
        }
    }

    private static func merged(_ fixed: [(String, String)], custom: [(key: String, value: String)]) -> [ContainerExec.Variable] {
        let overridden = Set(custom.map(\.key))
        return (fixed.filter { !overridden.contains($0.0) } + custom.map { ($0.key, $0.value) }).map { ContainerExec.Variable(name: $0.0, value: $0.1) }
    }

    static func hostEnvironment(inheriting environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var result = LoginShell.terminalEnvironment(inheriting: environment)
        result["TERM"] = "xterm-256color"
        result["COLORTERM"] = "truecolor"
        if result["LANG"] == nil { result["LANG"] = "en_US.UTF-8" }
        return result
    }

    static func signal(_ signal: Int32, group: Int32, target: EnvironmentTarget) -> ContainerExec? {
        guard group > 1, let name = signalName(signal) else { return nil }
        return target.exec(["kill", "-s", name, "--", "-\(group)"])
    }

    static func signalName(_ signal: Int32) -> String? {
        switch signal {
        case SIGHUP: "HUP"
        case SIGINT: "INT"
        case SIGTERM: "TERM"
        case SIGKILL: "KILL"
        default: nil
        }
    }
}

enum TerminalAttachScript {
    struct Location: Equatable, Sendable {
        let directory: URL
        let prefix: String
        let guestDirectory: String?
        var guestHome: URL? = nil

        static var host: Location {
            Location(directory: FileManager.default.temporaryDirectory, prefix: "heka-attach-", guestDirectory: nil)
        }

        static func environment(hostHome: URL) -> Location {
            Location(directory: hostHome.appendingPathComponent(".cache/heka", isDirectory: true), prefix: "attach-",
                     guestDirectory: EnvironmentPathMap.containerHome + "/.cache/heka", guestHome: hostHome)
        }

        func runPath(of script: URL) -> String {
            guestDirectory.map { $0 + "/" + script.lastPathComponent } ?? script.path
        }
    }

    static func make(command: [String], environment: [String: String], in location: Location = .host) throws -> (line: String, script: URL?) {
        let line = command.map(shellQuoted).joined(separator: " ")
        guard !environment.isEmpty else { return (line, nil) }
        if let home = location.guestHome {
            try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try? EnvironmentDisk.createGuestFolder(location.directory, in: home)
            guard !EnvironmentPathGuard.hasSymbolicLink(in: location.directory.path, below: home.path) else {
                throw WorkspaceError(message: String(localized: "Couldn’t prepare the agent’s terminal."))
            }
        }
        let script = location.directory.appendingPathComponent("\(location.prefix)\(UUID().uuidString).sh")
        let runPath = location.runPath(of: script)
        let exports = environment.sorted { $0.key < $1.key }.map { "export \($0.key)=\(shellQuoted($0.value))" }
        let body = (["rm -f -- \(shellQuoted(runPath))"] + exports + ["exec \(line)"]).joined(separator: "\n") + "\n"
        try writePrivately(body, to: script)
        return (" /bin/sh \(shellQuoted(runPath))", script)
    }

    static func writePrivately(_ text: String, to url: URL) throws {
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw WorkspaceError(message: String(localized: "Couldn’t prepare the agent’s terminal.")) }
        defer { Darwin.close(descriptor) }
        let bytes = Array(text.utf8)
        let written = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        guard written == bytes.count else {
            unlink(url.path)
            throw WorkspaceError(message: String(localized: "Couldn’t prepare the agent’s terminal."))
        }
    }

    static func shellQuoted(_ word: String) -> String {
        guard word.isEmpty || word.contains(where: { !($0.isLetter || $0.isNumber || "-_./=:@%+,".contains($0)) }) else { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

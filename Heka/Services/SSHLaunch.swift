import Foundation

enum SSHTmux {
    static let socket = "heka"
    static let sessionPrefix = "heka-"
    static let command = "tmux"

    static func sessionName(for terminalID: UUID) -> String {
        sessionPrefix + terminalID.uuidString.lowercased()
    }

    static func isHekaSession(_ name: String) -> Bool {
        guard name.hasPrefix(sessionPrefix), let id = UUID(uuidString: String(name.dropFirst(sessionPrefix.count))) else { return false }
        return sessionName(for: id) == name
    }

    static func attach(session: String, directory: String, shellCommand: String) -> String {
        let base = [command, "-u", "-L", socket, "-f", "/dev/null"]
        let create = base + ["new-session", "-A", "-s", session, "-c", directory, shellCommand]
        return "exec " + SSHShell.line(create) + " \\; " + SSHShell.line(["set-option", "-t", "=" + session, "status", "off"])
    }

    static func kill(session: String) -> String {
        SSHShell.script(SSHShell.line([command, "-L", socket, "kill-session", "-t", "=" + session]) + " 2>&1")
    }

    static func listSessions() -> String {
        SSHShell.script(SSHShell.line([command, "-L", socket, "list-sessions", "-F", "#{session_name}"]) + " 2>/dev/null; true")
    }

    static func sessions(in output: String) -> [String] {
        output.split(whereSeparator: \.isNewline).map(String.init).filter(isHekaSession).sorted()
    }

    static func hasNoSession(_ message: String) -> Bool {
        let text = message.lowercased()
        return text.contains("can't find session") || text.contains("no server running") || text.contains("no current") || text.contains("error connecting")
    }
}

struct SSHTerminalLaunch: Equatable, Sendable {
    var directory: String
    var command: [String] = []
    var keepsShell = false
    var terminalID: UUID
    var projectID: UUID? = nil
    var worktreeID: UUID? = nil

    static let loginShell = "\"${SHELL:-/bin/sh}\""

    var session: String { SSHTmux.sessionName(for: terminalID) }

    var innerScript: String {
        let run: String
        if command.isEmpty {
            run = "exec \(Self.loginShell) -l"
        } else {
            let invocation = "\(Self.loginShell) -lc 'exec \"$@\"' heka " + SSHShell.line(command)
            run = keepsShell ? "trap : INT; \(invocation); exec \(Self.loginShell) -l" : "exec \(invocation)"
        }
        var exports = [("TERM_PROGRAM", "Heka"), ("HEKA_TERMINAL_ID", terminalID.uuidString)]
        if let projectID { exports.append(("HEKA_PROJECT_ID", projectID.uuidString)) }
        if let worktreeID { exports.append(("HEKA_WORKTREE_ID", worktreeID.uuidString)) }
        let setup = "cd \(SSHShell.quote(directory)) 2>/dev/null || cd \"$HOME\""
        let environment = "export " + exports.map { "\($0.0)=\(SSHShell.quote($0.1))" }.joined(separator: " ")
        return [setup, environment, run].joined(separator: "\n")
    }

    func remoteCommand(tmux: Bool) -> String {
        guard tmux else { return SSHShell.script(innerScript) }
        let shellCommand = SSHShell.line(["sh", "-c", innerScript])
        return SSHShell.script(SSHTmux.attach(session: session, directory: directory, shellCommand: shellCommand))
    }
}

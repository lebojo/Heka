import Foundation

enum SSHFailure: LocalizedError, Equatable, Sendable {
    case invalidDestination(String)
    case unreachable(host: String, detail: String)
    case timedOut(host: String)
    case hostKeyUnknown(host: String)
    case hostKeyChanged(host: String)
    case authenticationFailed(host: String)
    case shellNotPOSIX(host: String)
    case disconnected(host: String)
    case failed(host: String, detail: String)

    var errorDescription: String? {
        switch self {
        case .invalidDestination(let detail):
            detail
        case .unreachable(let host, let detail):
            String(localized: "Heka can’t reach \(host). Check the address, your network and that the host accepts SSH connections. \(detail)")
        case .timedOut(let host):
            String(localized: "\(host) didn’t answer in time. Check your network and that the host is on.")
        case .hostKeyUnknown(let host):
            String(localized: "\(host) isn’t a known host yet. Check its fingerprint, then trust it to continue.")
        case .hostKeyChanged(let host):
            String(localized: "The host key of \(host) changed. Heka refused to connect, because someone may be impersonating the host. If you know the host was reinstalled, remove its old line from ~/.ssh/known_hosts (ssh-keygen -R \(host)) and connect again.")
        case .authenticationFailed(let host):
            String(localized: "\(host) refused the sign-in. Heka uses your SSH agent and keys and never asks for a password or passphrase. Test “ssh \(host)” in Terminal, and load your key with ssh-add if it has a passphrase.")
        case .shellNotPOSIX(let host):
            String(localized: "The login shell of \(host) isn’t POSIX compatible (fish or csh, for example). Change the account’s login shell to bash, zsh or sh, or start your usual shell from its profile only for interactive sessions.")
        case .disconnected(let host):
            String(localized: "Disconnected from \(host).")
        case .failed(let host, let detail):
            String(localized: "The connection to \(host) failed. \(detail)")
        }
    }

    var isHostKeyUnknown: Bool {
        if case .hostKeyUnknown = self { true } else { false }
    }

    static let sshExitStatus: Int32 = 255

    static func classify(status: Int32?, message: String, host: String) -> SSHFailure {
        guard let status else { return .timedOut(host: host) }
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard status == sshExitStatus else {
            return .failed(host: host, detail: text.isEmpty ? String(localized: "The command exited with code \(status).") : lastLine(of: text))
        }
        let lowered = text.lowercased()
        if lowered.contains("remote host identification has changed") || lowered.contains("host key for") && lowered.contains("has changed") {
            return .hostKeyChanged(host: host)
        }
        if lowered.contains("host key verification failed") {
            return .hostKeyUnknown(host: host)
        }
        if lowered.contains("permission denied") || lowered.contains("too many authentication failures") {
            return .authenticationFailed(host: host)
        }
        let unreachable = ["could not resolve hostname", "connection refused", "no route to host", "network is unreachable",
                           "connection timed out", "operation timed out", "connection closed by", "connection reset", "name or service not known"]
        if unreachable.contains(where: lowered.contains) { return .unreachable(host: host, detail: lastLine(of: text)) }
        if lowered.contains("bad configuration option") || lowered.contains("bad port") {
            return .invalidDestination(lastLine(of: text))
        }
        return .failed(host: host, detail: text.isEmpty ? String(localized: "ssh exited with code \(status).") : lastLine(of: text))
    }

    private static func lastLine(of text: String) -> String {
        String(text.split(whereSeparator: \.isNewline).last ?? "").trimmingCharacters(in: .whitespaces)
    }
}

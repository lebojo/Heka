import Foundation

struct SSHHostFacts: Equatable, Sendable {
    var home: String
    var system: String
    var hasGit: Bool
    var tmuxPath: String?

    var hasTmux: Bool { tmuxPath != nil }

    var warnings: [String] {
        var result: [String] = []
        if !hasGit { result.append(String(localized: "git isn’t installed on this host: Git features won’t work there.")) }
        if !hasTmux { result.append(String(localized: "tmux isn’t installed on this host: terminals are plain SSH sessions that end when the connection drops. Install tmux to keep them running.")) }
        return result
    }
}

enum SSHProbe {
    static let timeout: TimeInterval = 25
    static let limit = 16_384
    static let marker = "HEKA-LOGIN"

    static var command: String {
        let body = """
        echo "HEKA-HOME=$HOME"
        echo "HEKA-SYSTEM=$(uname -s 2>/dev/null)"
        if command -v git >/dev/null 2>&1; then echo "HEKA-GIT=1"; else echo "HEKA-GIT=0"; fi
        echo "HEKA-TMUX=$(command -v tmux 2>/dev/null)"
        """
        return "echo \"\(marker) $((1+2))\"; " + SSHShell.script(body)
    }

    static func parse(_ output: String, host: String) throws -> SSHHostFacts {
        var values: [Substring: String] = [:]
        var sawLogin = false
        for line in output.split(whereSeparator: \.isNewline) {
            if line == "\(marker) 3" { sawLogin = true; continue }
            guard line.hasPrefix("HEKA-"), let separator = line.firstIndex(of: "=") else { continue }
            values[line[line.index(line.startIndex, offsetBy: 5)..<separator]] = String(line[line.index(after: separator)...])
        }
        guard sawLogin else { throw SSHFailure.shellNotPOSIX(host: host) }
        func value(_ key: Substring) -> String? { values[key] }
        guard let home = value("HOME").flatMap(SSHRemotePath.normalized) else {
            throw SSHFailure.failed(host: host, detail: String(localized: "The host didn’t report a home folder."))
        }
        let tmux = value("TMUX").flatMap { $0.hasPrefix("/") ? SSHRemotePath.normalized($0) : nil }
        return SSHHostFacts(home: home, system: value("SYSTEM") ?? "", hasGit: value("GIT") == "1", tmuxPath: tmux)
    }
}

struct SSHHostKey: Equatable, Sendable {
    let line: String
    let type: String
    let fingerprint: String
}

struct SSHHostKeyChallenge: Equatable, Sendable {
    let host: String
    let knownHostsEntries: [String]
    let keys: [SSHHostKey]
    let knownHostsPath: String
}

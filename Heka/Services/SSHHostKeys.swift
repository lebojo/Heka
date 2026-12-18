import CryptoKit
import Foundation

enum SSHHostKeys {
    struct Resolved: Equatable, Sendable {
        var host: String
        var port: Int
        var knownHostsPath: String
        var unusableKnownHosts: String? = nil
        var alias: String? = nil
        var isProxied = false
        var knownHostsFiles: [String] = []

        var entry: String { alias ?? SSHHostKeys.entry(host: host, port: port) }
    }

    static let scanTimeout: TimeInterval = 15
    static let scanLimit = 32_768
    private static let typeCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-@.")
    private static let keyCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")
    private static let hostCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-:%")

    static func resolve(configuration: String, home: String = NSHomeDirectory()) -> Resolved? {
        var host: String?
        var port = SSHSpec.defaultPort
        var userFiles = ["~/.ssh/known_hosts"]
        var globalFiles: [String] = []
        var alias: String?
        var isProxied = false
        for line in configuration.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            switch parts[0].lowercased() {
            case "hostname": host = parts[1]
            case "port": port = Int(parts[1]) ?? port
            case "hostkeyalias": alias = parts[1]
            case "proxyjump", "proxycommand": isProxied = isProxied || parts[1].lowercased() != "none"
            case "userknownhostsfile": userFiles = words(parts[1]).isEmpty ? userFiles : words(parts[1])
            case "globalknownhostsfile": globalFiles = words(parts[1])
            default: continue
            }
        }
        guard let host, isValidName(host), (1...65_535).contains(port), alias.map(isValidName) ?? true else { return nil }
        let files = (userFiles + globalFiles).map { $0.hasPrefix("~/") ? home + $0.dropFirst(1) : $0 }.filter(isUsablePath)
        let knownHosts = userFiles[0]
        let path = knownHosts.hasPrefix("~/") ? home + knownHosts.dropFirst(1) : knownHosts
        guard isUsablePath(path) else {
            return Resolved(host: host, port: port, knownHostsPath: home + "/.ssh/known_hosts", unusableKnownHosts: knownHosts, alias: alias, isProxied: isProxied,
                            knownHostsFiles: files)
        }
        return Resolved(host: host, port: port, knownHostsPath: path, alias: alias, isProxied: isProxied, knownHostsFiles: files)
    }

    private static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix("-") && name.allSatisfy(hostCharacters.contains)
    }

    private static func isUsablePath(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("%") && !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }

    static func words(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var started = false
        var escaped = false
        for character in text {
            if escaped { current.append(character); escaped = false; continue }
            if character == "\\", quote != "'" { escaped = true; started = true; continue }
            if let open = quote {
                if character == open { quote = nil } else { current.append(character) }
            } else if character == "\"" || character == "'" {
                quote = character
                started = true
            } else if character == " " || character == "\t" {
                if started { result.append(current) }
                current = ""
                started = false
            } else {
                current.append(character)
                started = true
            }
        }
        if started { result.append(current) }
        return result
    }

    static func entry(host: String, port: Int) -> String {
        port == SSHSpec.defaultPort ? host : "[\(host)]:\(port)"
    }

    static func parseScan(_ output: String, entry: String) -> [SSHHostKey] {
        var seen = Set<String>()
        var keys: [SSHHostKey] = []
        for line in output.split(whereSeparator: \.isNewline) where !line.hasPrefix("#") {
            let fields = line.split(separator: " ")
            guard fields.count >= 3 else { continue }
            let type = String(fields[1]), blob = String(fields[2])
            guard type.hasPrefix("ssh-") || type.hasPrefix("ecdsa-") || type.hasPrefix("sk-"), type.allSatisfy(typeCharacters.contains),
                  blob.allSatisfy(keyCharacters.contains), let fingerprint = fingerprint(ofBase64: blob), seen.insert(type + blob).inserted else { continue }
            keys.append(SSHHostKey(line: "\(entry) \(type) \(blob)", type: type, fingerprint: fingerprint))
        }
        return keys
    }

    static func fingerprint(ofBase64 blob: String) -> String? {
        guard let data = Data(base64Encoded: blob), !data.isEmpty else { return nil }
        let digest = Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:" + digest
    }

    static func append(_ keys: [SSHHostKey], to path: String) throws {
        let url = URL(fileURLWithPath: path)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let present = Set(existing.split(whereSeparator: \.isNewline).map(String.init))
        let lines = keys.map(\.line).filter { !present.contains($0) }
        guard !lines.isEmpty else { return }
        let prefix = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        let text = prefix + lines.joined(separator: "\n") + "\n"
        if FileManager.default.fileExists(atPath: path) {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
        } else {
            guard FileManager.default.createFile(atPath: path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600]) else {
                throw SSHHostKeyError.unwritable(path)
            }
        }
    }
}

enum SSHHostKeyError: LocalizedError, Equatable {
    case noKeys(String)
    case unresolved(String)
    case unwritable(String)
    case notPending(String)
    case unusableKnownHosts(host: String, file: String)
    case proxied(String)

    var errorDescription: String? {
        switch self {
        case .noKeys(let host): String(localized: "Heka couldn’t read the host key of \(host). Run “ssh \(host)” in Terminal to check the fingerprint and accept it there.")
        case .unresolved(let host): String(localized: "Heka couldn’t read the SSH configuration for \(host). Run “ssh \(host)” in Terminal to accept its host key there.")
        case .unwritable(let path): String(localized: "Heka couldn’t save the host key to \(path). Check that this file is writable.")
        case .unusableKnownHosts(let host, let file): String(localized: "Heka can’t add a host key to “\(file)”, the known hosts file the SSH configuration sets for \(host): it must be one absolute path without tokens such as %h. Run “ssh \(host)” in Terminal to accept its host key there.")
        case .proxied(let host): String(localized: "\(host) is reached through a proxy, so Heka can’t read its host key directly. Run “ssh \(host)” in Terminal to check the fingerprint and accept it there.")
        case .notPending(let host): String(localized: "There is no host key to trust for \(host). Connect again.")
        }
    }
}

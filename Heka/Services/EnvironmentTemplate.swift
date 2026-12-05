import Darwin
import Foundation

struct EnvironmentTemplateReport: Equatable, Sendable {
    var copied: [String] = []
    var failed: [String] = []
    var withheld: [String] = []

    var isEmpty: Bool { copied.isEmpty && failed.isEmpty && withheld.isEmpty }
}

enum EnvironmentTemplate: String, CaseIterable, Identifiable, Sendable {
    case clean
    case mainConfiguration

    static let maximumFileSize = 10 * 1_024 * 1_024

    private static let excludedNames: Set<String> = [".credentials.json", "auth.json", ".DS_Store"]
    private static let excludedExtensions: Set<String> = ["db", "sqlite", "sqlite3", "db-wal", "db-shm", "jsonl", "log"]
    private static let secretExtensions: Set<String> = ["pem", "key", "p12", "pfx", "jks", "keystore"]

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .clean: "Clean"
        case .mainConfiguration: "Copy of This Mac’s configuration"
        }
    }

    var detail: LocalizedStringResource {
        switch self {
        case .clean: "An empty home folder. Sign in to the agents inside the environment."
        case .mainConfiguration: "Copies settings, instructions, skills, agents, commands and MCP servers. Never sign-ins, history or SSH keys."
        }
    }

    @discardableResult
    func apply(from source: URL, to target: URL, environment: [String: String] = [:]) -> EnvironmentTemplateReport {
        guard self == .mainConfiguration else { return EnvironmentTemplateReport() }
        var report = EnvironmentTemplateReport()
        let claude = Self.directory(environment["CLAUDE_CONFIG_DIR"], fallback: source.appendingPathComponent(".claude"))
        let codex = Self.directory(environment["CODEX_HOME"], fallback: source.appendingPathComponent(".codex"))
        let opencode = source.appendingPathComponent(".config/opencode", isDirectory: true)
        let copies: [(URL, URL, EnvironmentSecrets.Format)] = [
            (claude.appendingPathComponent("settings.json"), target.appendingPathComponent(".claude/settings.json"), .claudeSettings),
            (claude.appendingPathComponent("CLAUDE.md"), target.appendingPathComponent(".claude/CLAUDE.md"), .plain),
            (claude.appendingPathComponent("agents"), target.appendingPathComponent(".claude/agents"), .plain),
            (claude.appendingPathComponent("commands"), target.appendingPathComponent(".claude/commands"), .plain),
            (claude.appendingPathComponent("skills"), target.appendingPathComponent(".claude/skills"), .plain),
            (codex.appendingPathComponent("config.toml"), target.appendingPathComponent(".codex/config.toml"), .codexConfiguration),
            (codex.appendingPathComponent("AGENTS.md"), target.appendingPathComponent(".codex/AGENTS.md"), .plain),
            (source.appendingPathComponent(".agents/skills"), target.appendingPathComponent(".agents/skills"), .plain),
            (opencode.appendingPathComponent("opencode.json"), target.appendingPathComponent(".config/opencode/opencode.json"), .openCode),
            (opencode.appendingPathComponent("opencode.jsonc"), target.appendingPathComponent(".config/opencode/opencode.jsonc"), .openCode),
            (opencode.appendingPathComponent("agent"), target.appendingPathComponent(".config/opencode/agent"), .plain),
            (opencode.appendingPathComponent("command"), target.appendingPathComponent(".config/opencode/command"), .plain)
        ]
        for (from, to, format) in copies {
            let name = Self.displayName(from, home: source)
            do {
                if try Self.copy(from, to: to, format: format, home: source, report: &report) { report.copied.append(name) }
            } catch {
                report.failed.append(name)
            }
        }
        let claudeState = environment["CLAUDE_CONFIG_DIR"].map { _ in claude.appendingPathComponent(".claude.json") }
            ?? source.appendingPathComponent(".claude.json")
        do {
            let stripped = try Self.copyMCPServers(from: claudeState, to: target.appendingPathComponent(".claude.json"))
            if let stripped {
                report.copied.append(Self.displayName(claudeState, home: source) + " (MCP servers)")
                if stripped { report.withheld.append(Self.displayName(claudeState, home: source)) }
            }
        } catch {
            report.failed.append(Self.displayName(claudeState, home: source))
        }
        return report
    }

    private static func directory(_ custom: String?, fallback: URL) -> URL {
        guard let custom, !custom.isEmpty else { return fallback }
        return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
    }

    private static func displayName(_ url: URL, home: URL) -> String {
        let path = url.path
        let prefix = home.path.hasSuffix("/") ? home.path : home.path + "/"
        return path.hasPrefix(prefix) ? "~/" + path.dropFirst(prefix.count) : path
    }

    private static func isExcluded(_ name: String) -> Bool {
        excludedNames.contains(name) || excludedExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func isSecretFile(_ name: String) -> Bool {
        let lowercased = name.lowercased()
        return lowercased == ".env" || lowercased.hasPrefix(".env.") || lowercased.hasPrefix("id_")
            || secretExtensions.contains((lowercased as NSString).pathExtension)
    }

    private static func copy(_ source: URL, to destination: URL, format: EnvironmentSecrets.Format, home: URL,
                             report: inout EnvironmentTemplateReport) throws -> Bool {
        let fm = FileManager.default
        guard !isExcluded(source.lastPathComponent),
              let attributes = try? fm.attributesOfItem(atPath: source.path),
              let type = attributes[.type] as? FileAttributeType else { return false }
        switch type {
        case .typeRegular:
            guard !isSecretFile(source.lastPathComponent) else {
                report.withheld.append(displayName(source, home: home))
                return false
            }
            guard let size = attributes[.size] as? Int, size <= maximumFileSize, !fm.fileExists(atPath: destination.path) else { return false }
            let original = try Data(contentsOf: source)
            guard let filtered = EnvironmentSecrets.filter(original, as: format) else {
                report.withheld.append(displayName(source, home: home))
                return false
            }
            if filtered != original { report.withheld.append(displayName(source, home: home)) }
            try createFolder(destination.deletingLastPathComponent())
            try writePrivately(filtered, to: destination)
            return true
        case .typeDirectory:
            var copiedAny = false
            let children = try fm.contentsOfDirectory(atPath: source.path).sorted()
            for child in children {
                let isFolder = (try? fm.attributesOfItem(atPath: source.appendingPathComponent(child).path))?[.type] as? FileAttributeType == .typeDirectory
                if try copy(source.appendingPathComponent(child, isDirectory: isFolder), to: destination.appendingPathComponent(child, isDirectory: isFolder),
                            format: .plain, home: home, report: &report) {
                    copiedAny = true
                }
            }
            return copiedAny
        default:
            return false
        }
    }

    private static func createFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: EnvironmentDisk.privateFolderPermissions])
    }

    private static func writePrivately(_ data: Data, to destination: URL) throws {
        let permissions = mode_t(EnvironmentDisk.privateFilePermissions)
        let descriptor = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, permissions)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        guard fchmod(descriptor, permissions) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try handle.write(contentsOf: data)
        try handle.close()
    }

    private static func copyMCPServers(from source: URL, to destination: URL) throws -> Bool? {
        let fm = FileManager.default
        guard let type = (try? fm.attributesOfItem(atPath: source.path))?[.type] as? FileAttributeType, type == .typeRegular,
              let data = try? Data(contentsOf: source),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let original = object["mcpServers"] as? [String: Any], !original.isEmpty else { return nil }
        let servers = EnvironmentSecrets.withoutSecrets(original, inSection: true) as? [String: Any] ?? [:]
        let stripped = !NSDictionary(dictionary: servers).isEqual(to: original)
        var merged: [String: Any] = [:]
        if fm.fileExists(atPath: destination.path) {
            let existing = try Data(contentsOf: destination)
            guard let current = try JSONSerialization.jsonObject(with: existing) as? [String: Any] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            merged = current
        }
        var combined = servers
        for (name, value) in (merged["mcpServers"] as? [String: Any]) ?? [:] { combined[name] = value }
        merged["mcpServers"] = combined
        try createFolder(destination.deletingLastPathComponent())
        let output = try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys])
        try output.write(to: destination, options: .atomic)
        try fm.setAttributes([.posixPermissions: EnvironmentDisk.privateFilePermissions], ofItemAtPath: destination.path)
        return stripped
    }
}

enum EnvironmentSecrets {
    enum Format: Sendable {
        case plain, claudeSettings, openCode, codexConfiguration
    }

    private static let secretKeys: Set<String> = ["env", "headers", "apikey", "environment"]
    private static let secretSections: Set<String> = ["mcpservers", "provider", "mcp"]
    private static let settingsKeys: Set<String> = ["env", "apikeyhelper"]
    private static let tomlKeys: Set<String> = ["env", "headers", "http_headers", "api_key", "password"]

    static func filter(_ data: Data, as format: Format) -> Data? {
        switch format {
        case .plain: data
        case .claudeSettings: filteredJSON(data, removingTopLevel: settingsKeys)
        case .openCode: filteredJSON(data, removingTopLevel: [])
        case .codexConfiguration: String(data: data, encoding: .utf8).map { Data(filteredTOML($0).utf8) }
        }
    }

    static func withoutSecrets(_ value: Any, inSection: Bool = false) -> Any {
        if let object = value as? [String: Any] {
            var result: [String: Any] = [:]
            for (key, child) in object {
                let name = key.lowercased()
                if inSection, secretKeys.contains(name) { continue }
                result[key] = withoutSecrets(child, inSection: inSection || secretSections.contains(name))
            }
            return result
        }
        if let array = value as? [Any] { return array.map { withoutSecrets($0, inSection: inSection) } }
        return value
    }

    private static func filteredJSON(_ data: Data, removingTopLevel keys: Set<String>) -> Data? {
        guard let text = String(data: data, encoding: .utf8),
              let object = try? JSONSerialization.jsonObject(with: Data(jsonWithoutComments(text).utf8)) as? [String: Any] else { return nil }
        let kept = object.filter { !keys.contains($0.key.lowercased()) }
        guard let filtered = withoutSecrets(kept) as? [String: Any] else { return nil }
        if NSDictionary(dictionary: filtered).isEqual(to: object) { return data }
        return try? JSONSerialization.data(withJSONObject: filtered, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func jsonWithoutComments(_ text: String) -> String {
        let characters = Array(text)
        var output = ""
        var index = 0
        var inString = false
        while index < characters.count {
            let character = characters[index]
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if inString {
                output.append(character)
                if character == "\\", let next {
                    output.append(next)
                    index += 1
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
                output.append(character)
            } else if character == "/", next == "/" {
                while index < characters.count, characters[index] != "\n" { index += 1 }
                continue
            } else if character == "/", next == "*" {
                index += 2
                while index + 1 < characters.count, !(characters[index] == "*" && characters[index + 1] == "/") { index += 1 }
                index += 2
                continue
            } else if character == "," {
                var lookahead = index + 1
                while lookahead < characters.count, characters[lookahead].isWhitespace { lookahead += 1 }
                if lookahead < characters.count, characters[lookahead] == "}" || characters[lookahead] == "]" {
                    index += 1
                    continue
                }
                output.append(character)
            } else {
                output.append(character)
            }
            index += 1
        }
        return output
    }

    static func filteredTOML(_ text: String) -> String {
        var kept: [Substring] = []
        var table: [String] = []
        var skipsTable = false
        var dropsValue = false
        var openString: String?
        var depth = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if let delimiter = openString {
                if !dropsValue { kept.append(line) }
                if line.components(separatedBy: delimiter).count % 2 == 0 { openString = nil }
                continue
            }
            if depth > 0 {
                if !dropsValue { kept.append(line) }
                depth += bracketBalance(of: line)
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") {
                let header = trimmed.split(separator: "#").first.map(String.init) ?? ""
                table = dottedKey(header.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t")))
                skipsTable = isSecret(table)
                if !skipsTable { kept.append(line) }
                continue
            }
            let assignment = trimmed.hasPrefix("#") ? nil : trimmed.firstIndex(of: "=")
            let key = assignment.map { dottedKey(String(trimmed[..<$0])) } ?? []
            dropsValue = skipsTable || (!key.isEmpty && isSecret(table + key))
            if !dropsValue { kept.append(line) }
            guard let assignment else { continue }
            let value = trimmed[trimmed.index(after: assignment)...]
            openString = ["\"\"\"", "'''"].first { value.components(separatedBy: $0).count % 2 == 0 }
            depth = openString == nil ? max(0, bracketBalance(of: value)) : 0
        }
        return kept.joined(separator: "\n")
    }

    private static func isSecret(_ path: [String]) -> Bool {
        path.contains { tomlKeys.contains($0) || $0.contains("bearer_token") }
            || (path.contains("shell_environment_policy") && path.contains("set"))
    }

    private static func dottedKey(_ text: String) -> [String] {
        text.split(separator: ".").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'")).lowercased() }.filter { !$0.isEmpty }
    }

    private static func bracketBalance(of text: Substring) -> Int {
        var balance = 0
        var quote: Character?
        var escaped = false
        for character in text {
            if let current = quote {
                if escaped { escaped = false } else if character == "\\", current == "\"" { escaped = true } else if character == current { quote = nil }
                continue
            }
            switch character {
            case "\"", "'": quote = character
            case "#": return balance
            case "[", "{": balance += 1
            case "]", "}": balance -= 1
            default: break
            }
        }
        return balance
    }
}

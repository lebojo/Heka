import Foundation

struct EnvironmentTemplateReport: Equatable, Sendable {
    var copied: [String] = []
    var failed: [String] = []

    var isEmpty: Bool { copied.isEmpty && failed.isEmpty }
}

enum EnvironmentTemplate: String, CaseIterable, Identifiable, Sendable {
    case clean
    case mainConfiguration

    static let maximumFileSize = 10 * 1_024 * 1_024

    private static let excludedNames: Set<String> = [".credentials.json", "auth.json", ".DS_Store"]
    private static let excludedExtensions: Set<String> = ["db", "sqlite", "sqlite3", "db-wal", "db-shm", "jsonl", "log"]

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
        let copies: [(URL, URL)] = [
            (claude.appendingPathComponent("settings.json"), target.appendingPathComponent(".claude/settings.json")),
            (claude.appendingPathComponent("CLAUDE.md"), target.appendingPathComponent(".claude/CLAUDE.md")),
            (claude.appendingPathComponent("agents"), target.appendingPathComponent(".claude/agents")),
            (claude.appendingPathComponent("commands"), target.appendingPathComponent(".claude/commands")),
            (claude.appendingPathComponent("skills"), target.appendingPathComponent(".claude/skills")),
            (codex.appendingPathComponent("config.toml"), target.appendingPathComponent(".codex/config.toml")),
            (codex.appendingPathComponent("AGENTS.md"), target.appendingPathComponent(".codex/AGENTS.md")),
            (source.appendingPathComponent(".agents/skills"), target.appendingPathComponent(".agents/skills")),
            (opencode.appendingPathComponent("opencode.json"), target.appendingPathComponent(".config/opencode/opencode.json")),
            (opencode.appendingPathComponent("opencode.jsonc"), target.appendingPathComponent(".config/opencode/opencode.jsonc")),
            (opencode.appendingPathComponent("agent"), target.appendingPathComponent(".config/opencode/agent")),
            (opencode.appendingPathComponent("command"), target.appendingPathComponent(".config/opencode/command"))
        ]
        for (from, to) in copies {
            let name = Self.displayName(from, home: source)
            do {
                if try Self.copy(from, to: to) { report.copied.append(name) }
            } catch {
                report.failed.append(name)
            }
        }
        let claudeState = environment["CLAUDE_CONFIG_DIR"].map { _ in claude.appendingPathComponent(".claude.json") }
            ?? source.appendingPathComponent(".claude.json")
        do {
            if try Self.copyMCPServers(from: claudeState, to: target.appendingPathComponent(".claude.json")) {
                report.copied.append(Self.displayName(claudeState, home: source) + " (MCP servers)")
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

    private static func copy(_ source: URL, to destination: URL) throws -> Bool {
        let fm = FileManager.default
        guard !isExcluded(source.lastPathComponent),
              let attributes = try? fm.attributesOfItem(atPath: source.path),
              let type = attributes[.type] as? FileAttributeType else { return false }
        switch type {
        case .typeRegular:
            guard let size = attributes[.size] as? Int, size <= maximumFileSize, !fm.fileExists(atPath: destination.path) else { return false }
            try createFolder(destination.deletingLastPathComponent())
            try fm.copyItem(at: source, to: destination)
            try fm.setAttributes([.posixPermissions: EnvironmentDisk.privateFilePermissions], ofItemAtPath: destination.path)
            return true
        case .typeDirectory:
            var copiedAny = false
            let children = try fm.contentsOfDirectory(atPath: source.path).sorted()
            for child in children {
                let isFolder = (try? fm.attributesOfItem(atPath: source.appendingPathComponent(child).path))?[.type] as? FileAttributeType == .typeDirectory
                if try copy(source.appendingPathComponent(child, isDirectory: isFolder), to: destination.appendingPathComponent(child, isDirectory: isFolder)) {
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

    private static func copyMCPServers(from source: URL, to destination: URL) throws -> Bool {
        let fm = FileManager.default
        guard let type = (try? fm.attributesOfItem(atPath: source.path))?[.type] as? FileAttributeType, type == .typeRegular,
              let data = try? Data(contentsOf: source),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let servers = object["mcpServers"] as? [String: Any], !servers.isEmpty else { return false }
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
        return true
    }
}

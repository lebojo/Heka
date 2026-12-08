import Foundation

struct AgentSkillInstaller: Installer {
    static let mainName = "heka"
    static let names = [mainName, "heka-orchestration"]
    private static let fileName = "SKILL.md"
    private static let claudeConfigurationDirectory = Task {
        await LoginShell.variable("CLAUDE_CONFIG_DIR").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    }

    let name: String
    let content: String
    let sharedDirectory: URL
    let claudeDirectory: URL

    init(name: String = mainName, content: String, home: URL, claudeConfiguration: URL? = nil) {
        self.name = name
        self.content = content
        sharedDirectory = home.appending(path: ".agents/skills/\(name)")
        claudeDirectory = (claudeConfiguration ?? home.appending(path: ".claude")).appending(path: "skills/\(name)")
    }

    var version: Int { Self.version(of: content) }

    var updateLabel: String {
        name == Self.mainName ? "skill \(version)" : "skill \(name) \(version)"
    }

    static func bundledContent(of name: String) -> String? {
        Bundle.main.url(forResource: "SKILL", withExtension: "md", subdirectory: "skills/\(name)")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    static func load(_ name: String) async throws -> AgentSkillInstaller {
        guard let content = bundledContent(of: name) else { throw WorkspaceError(message: String(localized: "The skill is missing from the app.")) }
        let claudeConfiguration = await claudeConfigurationDirectory.value
        return AgentSkillInstaller(name: name, content: content, home: FileManager.default.homeDirectoryForCurrentUser,
                                   claudeConfiguration: claudeConfiguration)
    }

    var status: InstallationStatus {
        let versions = [sharedDirectory, claudeDirectory].map { installedContent(in: $0).map(Self.version) }
        let installed = versions.compactMap { $0 }
        guard let newest = installed.max() else { return .notInstalled }
        if newest < version { return .outdated }
        return installed.count == versions.count && installed.allSatisfy({ $0 == newest }) ? .installed : .incomplete
    }

    var pendingUpdate: String? {
        status == .outdated ? updateLabel : nil
    }

    func install() throws {
        let newest = [installedContent(in: sharedDirectory), installedContent(in: claudeDirectory), content]
            .compactMap { $0 }
            .max { Self.version(of: $0) < Self.version(of: $1) } ?? content
        if installedContent(in: sharedDirectory) != newest {
            try FileManager.default.createDirectory(at: sharedDirectory, withIntermediateDirectories: true)
            try Data(newest.utf8).write(to: sharedDirectory.appending(path: Self.fileName), options: .atomic)
        }
        guard installedContent(in: claudeDirectory) != newest else { return }
        if itemType(at: claudeDirectory) == .typeDirectory {
            try Data(newest.utf8).write(to: claudeDirectory.appending(path: Self.fileName), options: .atomic)
            return
        }
        if itemType(at: claudeDirectory) != nil { try FileManager.default.removeItem(atPath: claudeDirectory.path) }
        try FileManager.default.createDirectory(at: claudeDirectory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: claudeDirectory.path, withDestinationPath: sharedDirectory.path)
    }

    func uninstall() throws {
        try removeSkill(at: claudeDirectory)
        try removeSkill(at: sharedDirectory)
    }

    static func version(of content: String) -> Int {
        let lines = content.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces.union(["\u{FEFF}"])) }
        guard lines.first == "---" else { return 0 }
        for line in lines.dropFirst().prefix(while: { $0 != "---" }) where line.hasPrefix("version:") {
            let value = line.dropFirst("version:".count).prefix { $0 != "#" }
            return Int(value.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))) ?? 0
        }
        return 0
    }

    private func installedContent(in directory: URL) -> String? {
        try? String(contentsOf: directory.appending(path: Self.fileName), encoding: .utf8)
    }

    private func itemType(at url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    private func removeSkill(at directory: URL) throws {
        switch itemType(at: directory) {
        case .typeSymbolicLink?:
            try FileManager.default.removeItem(atPath: directory.path)
        case .typeDirectory?:
            let skill = directory.appending(path: Self.fileName)
            if itemType(at: skill) != nil { try FileManager.default.removeItem(at: skill) }
            if (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty == true {
                try FileManager.default.removeItem(at: directory)
            }
        default:
            return
        }
    }
}

extension AgentSkillInstaller {
    static let environmentSkillLimit = 262_144

    static func environmentSkillDirectories(of name: String) -> [String] {
        [".agents/skills/\(name)", ".claude/skills/\(name)"]
    }

    static func installInEnvironmentHome(_ home: URL) throws {
        for name in names {
            guard let content = bundledContent(of: name) else { continue }
            try installInEnvironmentHome(home, name: name, content: content)
        }
    }

    static func installInEnvironmentHome(_ home: URL, name: String = mainName, content: String) throws {
        for relative in environmentSkillDirectories(of: name) {
            guard !hasSymbolicLink(below: home, path: relative) else { continue }
            let directory = home.appending(path: relative)
            let file = directory.appending(path: fileName)
            if let installed = EnvironmentPathGuard.contents(of: file.path, within: [home.path], limit: environmentSkillLimit)
                .map({ String(decoding: $0, as: UTF8.self) }), version(of: installed) >= version(of: content) { continue }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(content.utf8).write(to: file, options: .atomic)
        }
    }

    private static func hasSymbolicLink(below home: URL, path: String) -> Bool {
        var current = home
        for component in path.split(separator: "/") {
            current = current.appending(path: String(component))
            guard let type = (try? FileManager.default.attributesOfItem(atPath: current.path))?[.type] as? FileAttributeType else { return false }
            if type == .typeSymbolicLink { return true }
        }
        return false
    }
}

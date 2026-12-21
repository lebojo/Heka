import Foundation

enum ConversationAgent: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, codex, copilot
    case openCode = "opencode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .copilot: "Copilot"
        case .openCode: "OpenCode"
        }
    }

    var permissionBypassFlag: String {
        switch self {
        case .claude: "--dangerously-skip-permissions"
        case .codex: "--dangerously-bypass-approvals-and-sandbox"
        case .copilot: "--allow-all"
        case .openCode: "--auto"
        }
    }

    func skipsPermissions(in arguments: [String]) -> Bool {
        let aliases = switch self {
        case .claude: ["--permission-mode=bypassPermissions"]
        case .codex: ["--yolo"]
        case .copilot, .openCode: [String]()
        }
        if arguments.contains(where: { $0 == permissionBypassFlag || aliases.contains($0) }) { return true }
        guard self == .claude, let index = arguments.firstIndex(of: "--permission-mode") else { return false }
        return arguments.dropFirst(index + 1).first == "bypassPermissions"
    }

    func launchCommand(skippingPermissions: Bool) -> [String] {
        [rawValue] + (skippingPermissions ? [permissionBypassFlag] : [])
    }

    func promptCommand(_ prompt: String, skippingPermissions: Bool) -> [String] {
        let promptArguments = switch self {
        case .claude, .codex: ["--", prompt]
        case .copilot: ["-i", prompt]
        case .openCode: ["--prompt=" + prompt]
        }
        return launchCommand(skippingPermissions: skippingPermissions) + promptArguments
    }

    func draftCommand(_ prompt: String) -> [String] {
        let arguments = switch self {
        case .claude: ["-p", "--disallowedTools", "Bash,Edit,Write,NotebookEdit,WebFetch", "--no-session-persistence", prompt]
        case .codex: ["exec", "--ephemeral", "--sandbox", "read-only", prompt]
        case .copilot: ["-p", prompt, "-s"]
        case .openCode: ["run", "--archived", "--agent", "plan", prompt]
        }
        return [rawValue] + arguments
    }

    func prompt(_ text: String, attaching images: [URL]) -> String {
        let references = images.map(imageReference)
        return (references + [text]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    var filePrefix: String {
        switch self {
        case .claude, .codex: ""
        case .copilot, .openCode: "@"
        }
    }

    private func imageReference(_ image: URL) -> String { filePrefix + image.path }

    func resumeCommand(sessionID: String, skippingPermissions: Bool = false, accountDirectory: String? = nil) -> [String]? {
        guard AgentConversation.isValidSessionID(sessionID) else { return nil }
        let command = switch self {
        case .claude: ["claude", "--resume", sessionID]
        case .codex: ["codex", "resume", sessionID]
        case .copilot: ["copilot", "--resume", sessionID]
        case .openCode: ["opencode", "--session", sessionID]
        }
        return self.command(command + (skippingPermissions ? [permissionBypassFlag] : []), inAccount: accountDirectory)
    }

    var accountVariable: String? {
        switch self {
        case .claude: "CLAUDE_CONFIG_DIR"
        case .codex: "CODEX_HOME"
        case .copilot, .openCode: nil
        }
    }

    var accountsUnavailableReason: String? {
        switch self {
        case .claude, .codex: nil
        case .copilot: String(localized: "Copilot keeps its sign-in in the macOS Keychain, outside its configuration folder, so a folder cannot hold a second account.")
        case .openCode: String(localized: "OpenCode has no setting for its sign-in folder; moving it would move every tool OpenCode starts too.")
        }
    }

    private static func isUsableAccountDirectory(_ directory: String) -> Bool {
        directory.hasPrefix("/") && !directory.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    func command(_ command: [String], inAccount directory: String?) -> [String] {
        guard let directory, Self.isUsableAccountDirectory(directory), let accountVariable, !command.isEmpty else { return command }
        return ["/usr/bin/env", "\(accountVariable)=\(directory)"] + command
    }

    var latestReleaseURL: URL {
        let package = switch self {
        case .claude: "@anthropic-ai/claude-code"
        case .codex: "@openai/codex"
        case .copilot: "@github/copilot"
        case .openCode: "@opencode/cli"
        }
        return URL(string: "https://registry.npmjs.org/\(package)/latest")!
    }

    var updateCommand: [String] { [rawValue, self == .openCode ? "upgrade" : "update"] }

    static func isUpdating(_ arguments: [String]) -> Bool {
        guard let last = arguments.last, ["update", "upgrade"].contains(last) else { return false }
        return arguments.count == 2 || (arguments.count == 3 && arguments[1].contains("/"))
    }

    static func resumes(_ command: [String]) -> Bool {
        command.count > 2 && ["--resume", "resume", "--session"].contains(command[1])
    }

    static func launched(by command: [String]) -> ConversationAgent? {
        guard let executable = command.first else { return nil }
        return ConversationAgent(rawValue: URL(fileURLWithPath: executable).lastPathComponent)
    }
}

struct AgentResume: Codable, Equatable, Sendable {
    private enum CodingKeys: String, CodingKey { case agent, sessionID, skipsPermissions, isNative, model, effort, mode, directory, accountDirectory }

    let agent: ConversationAgent
    let sessionID: String
    var skipsPermissions = false
    var isNative = false
    var model: String?
    var effort: String?
    var mode: String?
    var directory: String?
    var accountDirectory: String?

    var command: [String]? {
        agent.resumeCommand(sessionID: sessionID, skippingPermissions: skipsPermissions, accountDirectory: accountDirectory)
    }

    var inTerminal: AgentResume {
        var resume = self
        resume.isNative = false
        resume.model = nil
        resume.effort = nil
        resume.mode = nil
        resume.directory = nil
        return resume
    }
}

extension AgentResume {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agent = try container.decode(ConversationAgent.self, forKey: .agent)
        sessionID = try container.decode(String.self, forKey: .sessionID)
        skipsPermissions = try container.decodeIfPresent(Bool.self, forKey: .skipsPermissions) ?? false
        isNative = try container.decodeIfPresent(Bool.self, forKey: .isNative) ?? false
        model = try container.decodeIfPresent(String.self, forKey: .model)
        effort = try container.decodeIfPresent(String.self, forKey: .effort)
        mode = try container.decodeIfPresent(String.self, forKey: .mode)
        directory = try container.decodeIfPresent(String.self, forKey: .directory)
        accountDirectory = try container.decodeIfPresent(String.self, forKey: .accountDirectory)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(agent, forKey: .agent)
        try container.encode(sessionID, forKey: .sessionID)
        try container.encode(skipsPermissions, forKey: .skipsPermissions)
        if isNative { try container.encode(isNative, forKey: .isNative) }
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(effort, forKey: .effort)
        try container.encodeIfPresent(mode, forKey: .mode)
        try container.encodeIfPresent(directory, forKey: .directory)
        try container.encodeIfPresent(accountDirectory, forKey: .accountDirectory)
    }
}

struct AgentConversation: Codable, Identifiable, Equatable, Sendable {
    let agent: ConversationAgent
    let sessionID: String
    let title: String
    let updatedAt: Date
    var isRunning = false
    var accountDirectory: String? = nil

    var id: String { agent.rawValue + ":" + sessionID }
    var shortTitle: String { title.count > 40 ? String(title.prefix(39)) + "…" : title }

    static func isValidSessionID(_ sessionID: String) -> Bool {
        guard let first = sessionID.unicodeScalars.first, sessionID.utf8.count <= 128,
              CharacterSet.alphanumerics.contains(first) else { return false }
        return sessionID.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0)) }
    }

    var canResume: Bool { Self.isValidSessionID(sessionID) }

    var resumeCommand: [String]? { agent.resumeCommand(sessionID: sessionID, accountDirectory: accountDirectory) }
}

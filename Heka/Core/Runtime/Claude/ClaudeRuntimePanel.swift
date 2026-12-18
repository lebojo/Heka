import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

enum ClaudeRuntimePanelKind: String, CaseIterable, Sendable {
    case mcp, skills, context, usage, permissions, hooks, memory, agents, status, tasks
    case outputStyle = "output-style"

    init?(_ invocation: RuntimeSlashInvocation) {
        guard let kind = Self(rawValue: invocation.name), invocation.arguments.isEmpty || !kind.takesArguments else { return nil }
        self = kind
    }

    var takesArguments: Bool { self == .mcp || self == .outputStyle }

    static let addedCommands = [
        NativeAgentCommand(name: Self.skills.rawValue, summary: String(localized: "List skills and turn them on or off"), opensPanel: true),
        NativeAgentCommand(name: Self.memory.rawValue, summary: String(localized: "Show and edit the memory files Claude loads"), opensPanel: true),
        NativeAgentCommand(name: Self.permissions.rawValue, summary: String(localized: "Show the permission rules of this session"), opensPanel: true),
        NativeAgentCommand(name: Self.hooks.rawValue, summary: String(localized: "Show the configured hooks"), opensPanel: true),
        NativeAgentCommand(name: Self.status.rawValue, summary: String(localized: "Show the version, model and session details"), opensPanel: true),
        NativeAgentCommand(name: Self.tasks.rawValue, summary: String(localized: "List and stop background tasks"), opensPanel: true),
    ]

    static func marking(_ commands: [NativeAgentCommand]) -> [NativeAgentCommand] {
        let names = Set(allCases.map(\.rawValue))
        let marked = commands.map { command in
            var command = command
            command.opensPanel = names.contains(command.name)
            return command
        }
        let listed = Set(marked.map(\.name))
        return marked + addedCommands.filter { !listed.contains($0.name) }
    }
}

enum ClaudeRuntimePanelAction: Equatable, Sendable {
    case setServer(String, enabled: Bool)
    case reconnectServer(String)
    case authenticateServer(String)
    case setSkill(String, enabled: Bool)
    case reloadSkills
    case useSkill(String)
    case selectStyle(String)
    case stopTask(String)
    case showTaskOutput(String)
    case openFile(String)
    case revealFile(String)
    case openUserMemory
    case openProjectMemory
    case askAgent(String, task: String)
    case createAgent(String)

    enum ID {
        static let enable = "enable"
        static let disable = "disable"
        static let reconnect = "reconnect"
        static let authenticate = "authenticate"
        static let reload = "reload"
        static let use = "use"
        static let select = "select"
        static let stop = "stop"
        static let output = "output"
        static let open = "open"
        static let reveal = "reveal"
        static let userMemory = "open-user-memory"
        static let projectMemory = "open-project-memory"
        static let ask = "ask"
        static let create = "create"
    }

    init(_ request: AgentPanelRequest) throws {
        guard let kind = ClaudeRuntimePanelKind(rawValue: request.panelID) else { throw Self.unknown }
        let item = request.itemID ?? ""
        let input = request.input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch (kind, request.actionID) {
        case (.mcp, ID.enable) where !item.isEmpty: self = .setServer(item, enabled: true)
        case (.mcp, ID.disable) where !item.isEmpty: self = .setServer(item, enabled: false)
        case (.mcp, ID.reconnect) where !item.isEmpty: self = .reconnectServer(item)
        case (.mcp, ID.authenticate) where !item.isEmpty: self = .authenticateServer(item)
        case (.skills, ID.enable) where !item.isEmpty: self = .setSkill(item, enabled: true)
        case (.skills, ID.disable) where !item.isEmpty: self = .setSkill(item, enabled: false)
        case (.skills, ID.use) where !item.isEmpty: self = .useSkill(item)
        case (.skills, ID.reload): self = .reloadSkills
        case (.outputStyle, ID.select) where !item.isEmpty: self = .selectStyle(item)
        case (.tasks, ID.stop) where !item.isEmpty: self = .stopTask(item)
        case (.tasks, ID.output) where !item.isEmpty: self = .showTaskOutput(item)
        case (.memory, ID.open) where !item.isEmpty: self = .openFile(item)
        case (.memory, ID.reveal) where !item.isEmpty: self = .revealFile(item)
        case (.memory, ID.userMemory): self = .openUserMemory
        case (.memory, ID.projectMemory): self = .openProjectMemory
        case (.agents, ID.ask) where !item.isEmpty && !input.isEmpty: self = .askAgent(item, task: input)
        case (.agents, ID.create) where !input.isEmpty: self = .createAgent(input)
        default: throw Self.unknown
        }
    }

    var prompt: String? {
        switch self {
        case .useSkill(let name): "/\(name)"
        case .askAgent(let name, let task): String(localized: "Use the \(name) agent to: \(task)")
        case .createAgent(let description): String(localized: "Create a new subagent in .claude/agents: \(description)")
        default: nil
        }
    }

    private static let unknown = AgentRuntimeError.protocolError(String(localized: "Claude Code doesn’t offer this action."))
}

enum ClaudeRuntimeDesktop {
    static func open(_ url: URL) async {
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }

    static func reveal(_ url: URL) async {
        await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    static func openCreating(_ url: URL) async throws {
        if !FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        await open(url)
    }

    static func openAsText(_ url: URL) async {
        await MainActor.run {
            guard let editor = NSWorkspace.shared.urlForApplication(toOpen: .plainText) else {
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return
            }
            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    static func createWithoutFollowing(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        Darwin.close(descriptor)
    }

    static let memoryLimit = 1_048_576

    static func text(of data: Data, limit: Int = 20_000) -> String {
        let text = String(decoding: data.prefix(limit * 4), as: UTF8.self)
        return text.count > limit ? String(text.prefix(limit)) + "\n…" : text
    }
}

extension ClaudeRuntimeMessage {
    static func control(_ request: RuntimeJSON, requestID: String) -> RuntimeJSON {
        ["type": "control_request", "request_id": .string(requestID), "request": request]
    }

    static func panelRequest(_ action: ClaudeRuntimePanelAction, skillOverrides: [String: String]) -> RuntimeJSON? {
        switch action {
        case .setServer(let name, let enabled): ["subtype": "mcp_toggle", "serverName": .string(name), "enabled": .bool(enabled)]
        case .reconnectServer(let name): ["subtype": "mcp_reconnect", "serverName": .string(name)]
        case .authenticateServer(let name): ["subtype": "mcp_authenticate", "serverName": .string(name)]
        case .setSkill: ["subtype": "apply_flag_settings", "settings": ["skillOverrides": .object(skillOverrides.mapValues(RuntimeJSON.string))]]
        case .reloadSkills: ["subtype": "reload_skills"]
        case .selectStyle(let name): ["subtype": "update_settings", "source": "localSettings", "settings": ["outputStyle": .string(name)]]
        case .stopTask(let id): ["subtype": "stop_task", "task_id": .string(id)]
        case .showTaskOutput(let id): ["subtype": "get_task_output", "task_id": .string(id)]
        default: nil
        }
    }

    static func mcpReadResource(server: String, uri: String) -> RuntimeJSON {
        ["subtype": "mcp_read_resource", "serverName": .string(server), "uri": .string(uri)]
    }

    static func mcpCall(tool: String, arguments: RuntimeJSON) -> RuntimeJSON {
        ["subtype": "mcp_call", "tool": .string(tool), "arguments": arguments,
         "check_permissions": true, "result_not_for_model": true, "soft_error_result": true]
    }

    static let mcpStatus: RuntimeJSON = ["subtype": "mcp_status"]
    static let fullContextUsage: RuntimeJSON = ["subtype": "get_context_usage"]
    static let contextSummary: RuntimeJSON = ["subtype": "get_context_usage", "detail": "summary"]
    static let usage: RuntimeJSON = ["subtype": "get_usage", "skip_behaviors": true]
    static let permissionRules: RuntimeJSON = ["subtype": "list_permission_rules"]
    static let hooksListing: RuntimeJSON = ["subtype": "get_hooks_listing"]
    static let settings: RuntimeJSON = ["subtype": "get_settings"]
}

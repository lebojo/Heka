import Foundation

enum CopilotRuntimePanelKind: String, CaseIterable, Sendable {
    case skills, mcp, plugin, agent, model, context, usage, tasks, instructions, lsp, session, permissions, chronicle

    private static let aliases = ["models": "model", "sessions": "session", "agents": "agent"]

    init?(_ invocation: RuntimeSlashInvocation) {
        guard let kind = Self(rawValue: Self.aliases[invocation.name] ?? invocation.name) else { return nil }
        guard invocation.arguments.isEmpty || kind.ignoresArguments else { return nil }
        self = kind
    }

    var ignoresArguments: Bool {
        switch self {
        case .agent, .model, .tasks, .instructions, .lsp, .permissions: true
        default: false
        }
    }

    var extraCommand: NativeAgentCommand? {
        switch self {
        case .agent: NativeAgentCommand(name: rawValue, summary: "Browse and select custom agents", opensPanel: true)
        case .model: NativeAgentCommand(name: rawValue, summary: "Select the AI model and reasoning effort for this session", opensPanel: true)
        case .tasks: NativeAgentCommand(name: rawValue, summary: "View background tasks and scheduled prompts", opensPanel: true)
        case .instructions: NativeAgentCommand(name: rawValue, summary: "View the custom instruction files loaded in this session", opensPanel: true)
        case .lsp: NativeAgentCommand(name: rawValue, summary: "View and toggle language servers", opensPanel: true)
        case .permissions: NativeAgentCommand(name: rawValue, summary: "View the permission policy, allowed directories and session approvals", opensPanel: true)
        default: nil
        }
    }

    static func commands(adding listed: [NativeAgentCommand]) -> [NativeAgentCommand] {
        var commands = listed.map { command in
            var command = command
            command.opensPanel = Self(rawValue: command.name) != nil
            return command
        }
        for extra in allCases.compactMap(\.extraCommand) where !commands.contains(where: { $0.name == extra.name }) {
            commands.append(extra)
        }
        return commands
    }
}

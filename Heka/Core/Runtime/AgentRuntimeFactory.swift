import Foundation

enum AgentRuntimes {
    static let environmentAgents: Set<ConversationAgent> = [.claude, .copilot]

    static func make(for agent: ConversationAgent) -> (any AgentRuntime)? {
        switch agent {
        case .claude: ClaudeRuntime()
        case .codex: CodexRuntime()
        case .copilot: CopilotRuntime()
        case .openCode: OpenCodeRuntime()
        }
    }

    static func make(for agent: ConversationAgent, in environmentID: UUID) -> (any AgentRuntime)? {
        guard environmentID != HekaEnvironment.mainID else { return make(for: agent) }
        switch agent {
        case .claude: return ClaudeRuntime(launcher: ContainerRuntimeLauncher(environmentID: environmentID))
        case .copilot: return CopilotRuntime(server: CopilotRuntimeServers.server(for: environmentID))
        case .codex, .openCode: return nil
        }
    }

    static func supports(_ agent: ConversationAgent) -> Bool {
        make(for: agent) != nil
    }

    static func supports(_ agent: ConversationAgent, in environmentID: UUID) -> Bool {
        supports(agent) && (environmentID == HekaEnvironment.mainID || environmentAgents.contains(agent))
    }

    static var supported: [ConversationAgent] {
        ConversationAgent.allCases.filter(supports)
    }
}

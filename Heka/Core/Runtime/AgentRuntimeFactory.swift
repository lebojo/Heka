import Foundation

enum AgentRuntimes {
    static let environmentAgents: Set<ConversationAgent> = [.claude, .copilot]

    static func make(for agent: ConversationAgent, accountDirectory: String? = nil) -> (any AgentRuntime)? {
        switch agent {
        case .claude: ClaudeRuntime(accountDirectory: accountDirectory)
        case .codex: accountDirectory == nil ? CodexRuntime() : nil
        case .copilot: accountDirectory == nil ? CopilotRuntime() : nil
        case .openCode: accountDirectory == nil ? OpenCodeRuntime() : nil
        }
    }

    static func make(for agent: ConversationAgent, in environmentID: UUID, accountDirectory: String? = nil) -> (any AgentRuntime)? {
        guard !SSHTargets.shared.isSSH(environmentID) else { return nil }
        guard environmentID != HekaEnvironment.mainID else { return make(for: agent, accountDirectory: accountDirectory) }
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
        supports(agent) && !SSHTargets.shared.isSSH(environmentID) && (environmentID == HekaEnvironment.mainID || environmentAgents.contains(agent))
    }

    static var supported: [ConversationAgent] {
        ConversationAgent.allCases.filter(supports)
    }
}

import Foundation

enum AgentRuntimes {
    static func make(for agent: ConversationAgent) -> (any AgentRuntime)? {
        switch agent {
        case .claude: ClaudeRuntime()
        case .codex: CodexRuntime()
        case .copilot: CopilotRuntime()
        case .openCode: OpenCodeRuntime()
        }
    }

    static func supports(_ agent: ConversationAgent) -> Bool {
        make(for: agent) != nil
    }

    static var supported: [ConversationAgent] {
        ConversationAgent.allCases.filter(supports)
    }
}

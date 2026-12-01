import Foundation

enum AgentRequest: Hashable, Sendable {
    case commit
    case changeRequest(baseBranch: String)
    case reviewFix(prompt: String, agent: ConversationAgent)

    func prompt(from prompts: AgentPrompts) -> String {
        switch self {
        case .commit: prompts.commit
        case .changeRequest(let baseBranch): prompts.changeRequest + "\n\nBase branch: \(baseBranch)"
        case .reviewFix(let prompt, _): prompt
        }
    }

    func launch(from launch: AgentLaunch) -> AgentLaunch {
        guard case .reviewFix(_, let agent) = self else { return launch }
        var chosen = launch
        chosen.agent = agent
        return chosen
    }
}

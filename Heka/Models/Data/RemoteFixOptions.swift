import Foundation

struct AgentChoices: Codable, Equatable, Sendable {
    var integrated: [ConversationAgent]
    var generic: [AgentDefinition]

    static let integratedOnly = AgentChoices(integrated: ConversationAgent.allCases, generic: [])
}

struct RemoteFixOptions: Codable, Equatable, Sendable {
    var prompt: String
    var launch: AgentLaunch
    var choices: AgentChoices
}

import Foundation

struct AgentApproval: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case command, fileChange, permission, question
    }

    enum Decision: String, Codable, CaseIterable, Sendable {
        case allowOnce, allowForSession, deny, cancel
    }

    let id: String
    let kind: Kind
    let title: String
    var detail: String?
    var command: String?
    var paths: [String] = []
    var diff: String?
    var choices: [String] = []
    var allowsFreeform = false
    var decisions: [Decision] = []
    var toolCallID: String?
}

enum AgentApprovalResponse: Codable, Equatable, Sendable {
    case decision(AgentApproval.Decision)
    case answer(String)
}

enum AgentTurnOutcome: String, Codable, Sendable {
    case completed, failed, interrupted
}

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
    var choiceDetails: [String: String]?
    var isMultipleChoice: Bool?

    var allowsSeveralChoices: Bool { isMultipleChoice == true }

    func detail(of choice: String) -> String? {
        guard let detail = choiceDetails?[choice], !detail.isEmpty else { return nil }
        return detail
    }

    func accepts(_ response: AgentApprovalResponse) -> Bool {
        switch response {
        case .decision(let decision): decisions.isEmpty || decisions.contains(decision)
        case .answer(let text): kind == .question && (allowsFreeform || choices.contains(text) || isSeveralChoices(text))
        }
    }

    static func answer(picking choices: [String], adding custom: String) -> String {
        let custom = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        return (choices + (custom.isEmpty || choices.contains(custom) ? [] : [custom])).joined(separator: "\n")
    }

    static func picks(in answer: String) -> [String] {
        answer.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func isSeveralChoices(_ answer: String) -> Bool {
        let picks = Self.picks(in: answer)
        let offered = Set(choices.map { $0.trimmingCharacters(in: .whitespaces) })
        return allowsSeveralChoices && !picks.isEmpty && picks.allSatisfy(offered.contains)
    }
}

enum AgentApprovalResponse: Codable, Equatable, Sendable {
    case decision(AgentApproval.Decision)
    case answer(String)
}

enum AgentTurnOutcome: String, Codable, Sendable {
    case completed, failed, interrupted
}

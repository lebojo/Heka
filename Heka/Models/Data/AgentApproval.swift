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
    var questions: [AgentApproval]?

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
        let custom = singleLine(custom)
        return (choices + (custom.isEmpty || choices.contains(custom) ? [] : [custom])).joined(separator: "\n")
    }

    static func line(picking choices: [String], adding custom: String) -> String {
        lines(of: answer(picking: choices, adding: custom)).joined(separator: ", ")
    }

    static func picks(in answer: String, offering labels: [String]) -> [String] {
        let offered = Set(labels.map { $0.trimmingCharacters(in: .whitespaces) })
        var picks: [String] = []
        var custom: [String] = []
        for line in lines(of: answer) {
            if offered.contains(line) {
                picks.append(line)
            } else if let parts = offeredParts(of: line, in: offered) {
                picks += parts
            } else {
                custom.append(line)
            }
        }
        return custom.isEmpty ? picks : picks + [custom.joined(separator: " ")]
    }

    private static func singleLine(_ text: String) -> String {
        lines(of: text).joined(separator: " ")
    }

    private static func lines(of text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func offeredParts(of line: String, in offered: Set<String>) -> [String]? {
        let parts = line.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.count > 1 && parts.allSatisfy(offered.contains) ? parts : nil
    }

    private func isSeveralChoices(_ answer: String) -> Bool {
        let picks = Self.picks(in: answer, offering: choices)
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

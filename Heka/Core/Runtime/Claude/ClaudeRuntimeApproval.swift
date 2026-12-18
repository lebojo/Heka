import Foundation

struct ClaudeRuntimeApproval: Equatable, Sendable {
    let approval: AgentApproval
    let requestID: String
    let toolUseID: String?
    let input: RuntimeJSON
    let suggestions: [RuntimeJSON]
    let questions: [String]

    static let questionTool = "AskUserQuestion"
    private static let viewCallPrefix = "toolu_mcp_call_"

    static func isViewCall(_ request: RuntimeJSON) -> Bool {
        request["tool_use_id"]?.string?.hasPrefix(viewCallPrefix) == true
    }

    init(requestID: String, request: RuntimeJSON) {
        let toolName = request["tool_name"]?.string ?? String(localized: "Tool")
        let input = request["input"] ?? .object([:])
        self.requestID = requestID
        toolUseID = request["tool_use_id"]?.string
        self.input = input
        suggestions = request["permission_suggestions"]?.array ?? []
        let questionItems = toolName == Self.questionTool ? input["questions"]?.array ?? [] : []
        questions = questionItems.compactMap { $0["question"]?.string }
        approval = toolName == Self.questionTool
            ? Self.question(id: requestID, items: questionItems, toolUseID: toolUseID)
            : Self.permission(id: requestID, toolName: toolName, request: request, canRemember: !suggestions.isEmpty)
    }

    func reply(_ response: AgentApprovalResponse) -> RuntimeJSON {
        .object(["type": "control_response",
                 "response": .object(["subtype": "success", "request_id": .string(requestID), "response": result(for: response)])])
    }

    private func result(for response: AgentApprovalResponse) -> RuntimeJSON {
        switch (response, approval.kind) {
        case (.answer(let text), .question): allow(input: answered(text))
        case (.answer(let text), _): deny(text, interrupt: false)
        case (.decision, .question): deny("The user dismissed the question without answering.", interrupt: false)
        case (.decision(.allowOnce), _): allow(input: input)
        case (.decision(.allowForSession), _): allow(input: input, permissions: sessionPermissions)
        case (.decision(.cancel), _): deny("The user stopped this tool use and wants to tell you what to do instead.", interrupt: true)
        case (.decision(.deny), _): deny("The user denied this tool use.", interrupt: false)
        }
    }

    private func allow(input: RuntimeJSON, permissions: [RuntimeJSON] = []) -> RuntimeJSON {
        var fields: [String: RuntimeJSON] = ["behavior": "allow", "updatedInput": input]
        if let toolUseID { fields["toolUseID"] = .string(toolUseID) }
        if !permissions.isEmpty { fields["updatedPermissions"] = .array(permissions) }
        return .object(fields)
    }

    private func deny(_ message: String, interrupt: Bool) -> RuntimeJSON {
        var fields: [String: RuntimeJSON] = ["behavior": "deny", "message": .string(message), "interrupt": .bool(interrupt)]
        if let toolUseID { fields["toolUseID"] = .string(toolUseID) }
        return .object(fields)
    }

    var sessionPermissions: [RuntimeJSON] {
        let rules = suggestions.filter { $0["type"]?.string != "setMode" }
        let chosen = rules.contains { $0["type"]?.string == "addRules" } ? rules : suggestions
        return chosen.map { suggestion in
            guard case .object(var fields) = suggestion else { return suggestion }
            fields["destination"] = "session"
            return .object(fields)
        }
    }

    func answered(_ text: String) -> RuntimeJSON {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let perQuestion = questions.count > 1 && lines.count == questions.count
        let whole = approval.allowsSeveralChoices ? lines.joined(separator: ", ") : text
        let answers = questions.enumerated().map { index, question in
            (question, RuntimeJSON.string(perQuestion ? lines[index] : whole))
        }
        guard case .object(var fields) = input else { return input }
        fields["answers"] = .object(Dictionary(answers) { $1 })
        return .object(fields)
    }

    private static func question(id: String, items: [RuntimeJSON], toolUseID: String?) -> AgentApproval {
        guard items.count > 1 else { return question(id: id, item: items.first ?? .object([:]), toolUseID: toolUseID) }
        let parts = items.enumerated().map { index, item in
            question(id: "\(id)#\(index)", item: item, toolUseID: toolUseID)
        }
        return AgentApproval(id: id, kind: .question, title: String(localized: "Claude has questions"), allowsFreeform: true,
                             decisions: [.cancel], toolCallID: toolUseID, questions: parts)
    }

    private static func question(id: String, item: RuntimeJSON, toolUseID: String?) -> AgentApproval {
        let options = item["options"]?.array ?? []
        let details = options.reduce(into: [String: String]()) { details, option in
            guard let label = option["label"]?.string, let description = option["description"]?.string, !description.isEmpty else { return }
            details[label] = description
        }
        return AgentApproval(id: id, kind: .question, title: item["question"]?.string ?? String(localized: "Claude has a question"),
                             detail: item["header"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                             choices: options.compactMap { $0["label"]?.string }, allowsFreeform: true,
                             decisions: [.cancel], toolCallID: toolUseID, choiceDetails: details.isEmpty ? nil : details,
                             isMultipleChoice: item["multiSelect"]?.bool == true ? true : nil)
    }

    private static func permission(id: String, toolName: String, request: RuntimeJSON, canRemember: Bool) -> AgentApproval {
        let input = request["input"] ?? .object([:])
        let display = request["display_name"]?.string ?? toolName
        let command = input["command"]?.string
        let filePath = input["file_path"]?.string ?? input["notebook_path"]?.string
        let kind: AgentApproval.Kind = command != nil ? .command : filePath != nil && diff(for: input) != nil ? .fileChange : .permission
        let paths = [filePath, request["blocked_path"]?.string].compactMap { $0 }.reduce(into: [String]()) { list, path in
            if !list.contains(path) { list.append(path) }
        }
        let reason = request["description"]?.string ?? request["decision_reason"]?.string
            ?? (command == nil && filePath == nil ? ClaudeRuntimeTool.summary(of: input) : nil)
        let fromView = Self.isViewCall(request)
        let detail = fromView ? [String(localized: "An interactive view asked to run this tool."), reason].compactMap { $0 }.joined(separator: "\n") : reason
        let decisions: [AgentApproval.Decision] = canRemember ? [.allowOnce, .allowForSession, .deny, .cancel] : [.allowOnce, .deny, .cancel]
        return AgentApproval(id: id, kind: kind, title: request["title"]?.string ?? String(localized: "Allow \(display)?"),
                             detail: detail.flatMap { $0.isEmpty ? nil : $0 }, command: command, paths: paths,
                             diff: diff(for: input), decisions: decisions, toolCallID: request["tool_use_id"]?.string)
    }

    private static func diff(for input: RuntimeJSON) -> String? {
        if let old = input["old_string"]?.string, let new = input["new_string"]?.string {
            return prefixed(old, with: "-") + "\n" + prefixed(new, with: "+")
        }
        if let edits = input["edits"]?.array {
            let parts = edits.compactMap { edit -> String? in
                guard let old = edit["old_string"]?.string, let new = edit["new_string"]?.string else { return nil }
                return prefixed(old, with: "-") + "\n" + prefixed(new, with: "+")
            }
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
        return (input["content"]?.string ?? input["new_source"]?.string).map { prefixed($0, with: "+") }
    }

    private static func prefixed(_ text: String, with marker: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { marker + $0 }.joined(separator: "\n")
    }
}

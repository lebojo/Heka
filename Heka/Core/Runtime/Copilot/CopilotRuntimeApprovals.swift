import Foundation

enum CopilotRuntimeApprovals {
    static func permission(from data: RuntimeJSON) -> AgentApproval? {
        guard let id = data["requestId"]?.string, let request = data["permissionRequest"] else { return nil }
        let kind = request["kind"]?.string ?? ""
        let intention = request["intention"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        let sessionApproval = request["canOfferSessionApproval"]?.bool == true || kind == "mcp" || kind == "read"
        let decisions: [AgentApproval.Decision] = sessionApproval ? [.allowOnce, .allowForSession, .deny] : [.allowOnce, .deny]
        let toolCallID = request["toolCallId"]?.string
        switch kind {
        case "shell":
            return AgentApproval(id: id, kind: .command, title: String(localized: "Run a command"),
                                 detail: [intention, request["warning"]?.string].compactMap { $0 }.joined(separator: "\n").nilIfEmpty,
                                 command: request["fullCommandText"]?.string,
                                 paths: request["possiblePaths"]?.array?.compactMap(\.string) ?? [],
                                 decisions: decisions, toolCallID: toolCallID)
        case "write":
            let path = request["fileName"]?.string ?? request["resolvedPath"]?.string
            return AgentApproval(id: id, kind: .fileChange, title: String(localized: "Edit a file"), detail: intention,
                                 paths: path.map { [$0] } ?? [], diff: request["diff"]?.string,
                                 decisions: decisions, toolCallID: toolCallID)
        case "read":
            let path = request["path"]?.string ?? request["resolvedPath"]?.string
            return AgentApproval(id: id, kind: .permission, title: String(localized: "Read a file"), detail: intention,
                                 paths: path.map { [$0] } ?? [], decisions: decisions, toolCallID: toolCallID)
        case "url":
            return AgentApproval(id: id, kind: .permission, title: String(localized: "Open a web address"),
                                 detail: [request["url"]?.string, intention].compactMap { $0 }.joined(separator: "\n").nilIfEmpty,
                                 decisions: decisions, toolCallID: toolCallID)
        case "mcp":
            let tool = request["toolTitle"]?.string ?? request["toolName"]?.string ?? ""
            let server = request["serverDisplayName"]?.string ?? request["serverName"]?.string ?? ""
            return AgentApproval(id: id, kind: .permission, title: String(localized: "Use \(tool) from \(server)"),
                                 detail: request["args"].map(\.compactText), decisions: decisions, toolCallID: toolCallID)
        default:
            let name = request["toolName"]?.string ?? request["name"]?.string ?? kind
            let detail = intention ?? request["toolDescription"]?.string ?? request["description"]?.string
                ?? request["fact"]?.string ?? request["hookMessage"]?.string
            return AgentApproval(id: id, kind: .permission, title: String(localized: "Allow \(name)"), detail: detail,
                                 decisions: decisions, toolCallID: toolCallID)
        }
    }

    static func question(from data: RuntimeJSON, fallbackID: String? = nil) -> AgentApproval? {
        guard let id = data["requestId"]?.string ?? fallbackID, let question = data["question"]?.string else { return nil }
        let choices = data["choices"]?.array?.compactMap(\.string) ?? []
        return AgentApproval(id: id, kind: .question, title: question, choices: choices,
                             allowsFreeform: data["allowFreeform"]?.bool ?? choices.isEmpty,
                             decisions: [.cancel], toolCallID: data["toolCallId"]?.string)
    }

    static func permissionResult(for response: AgentApprovalResponse) -> RuntimeJSON {
        switch response {
        case .decision(.allowOnce): ["kind": "approve-once"]
        case .decision(.allowForSession): ["kind": "approve-for-session"]
        case .decision(.deny), .decision(.cancel): ["kind": "reject"]
        case .answer(let feedback): ["kind": "reject", "feedback": .string(feedback)]
        }
    }

    static func userInputResponse(for response: AgentApprovalResponse, choices: [String]) -> RuntimeJSON {
        switch response {
        case .answer(let answer): ["answer": .string(answer), "wasFreeform": .bool(!choices.contains(answer))]
        case .decision: ["answer": "", "wasFreeform": true]
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

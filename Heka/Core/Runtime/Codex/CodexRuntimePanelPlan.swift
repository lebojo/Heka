import Foundation

struct CodexRuntimePanelCall: Equatable, Sendable {
    let method: String
    let params: RuntimeJSON
}

struct CodexRuntimePanelPlan: Equatable, Sendable {
    enum Change: Equatable, Sendable {
        case none, reload, model(String), effort(String), permissions(CodexRuntimePermissions)
    }

    enum Next: Equatable, Sendable {
        case refresh, authorize, close(String?), prompt(String)
    }

    var calls: [CodexRuntimePanelCall] = []
    var change = Change.none
    var next = Next.refresh

    static func plan(for request: AgentPanelRequest, in panel: AgentPanel, threadID: String) throws -> CodexRuntimePanelPlan {
        guard let kind = CodexRuntimePanelKind(rawValue: panel.id) else { throw unsupported }
        typealias ID = CodexRuntimePanels.ActionID
        if request.actionID == ID.reload, request.itemID == nil {
            return kind == .mcp ? CodexRuntimePanelPlan(calls: [CodexRuntimePanelCall(method: "config/mcpServer/reload", params: [:])])
                : CodexRuntimePanelPlan(change: .reload)
        }
        switch (kind, request.actionID) {
        case (.rename, ID.rename):
            let name = try text(request.input)
            return CodexRuntimePanelPlan(calls: [call("thread/name/set", ["threadId": .string(threadID), "name": .string(name)])],
                                         next: .close(String(localized: "Thread renamed to “\(name)”.")))
        case (.goal, ID.set):
            return CodexRuntimePanelPlan(calls: [call("thread/goal/set", ["threadId": .string(threadID), "objective": .string(try text(request.input)), "status": "active"])])
        case (.goal, ID.pause), (.goal, ID.resume):
            let status: RuntimeJSON = request.actionID == ID.pause ? "paused" : "active"
            return CodexRuntimePanelPlan(calls: [call("thread/goal/set", ["threadId": .string(threadID), "status": status])])
        case (.goal, ID.clear):
            return CodexRuntimePanelPlan(calls: [call("thread/goal/clear", ["threadId": .string(threadID)])])
        default:
            break
        }
        let item = try item(request.itemID, in: panel)
        switch (kind, request.actionID) {
        case (.skills, ID.toggle):
            return CodexRuntimePanelPlan(calls: [call("skills/config/write", ["path": .string(item.id), "enabled": .bool(item.state != .on)])], change: .reload)
        case (.skills, ID.use):
            return CodexRuntimePanelPlan(next: .prompt("/" + item.title))
        case (.mcp, ID.toggle):
            return CodexRuntimePanelPlan(calls: [configWrite("mcp_servers.\(item.id).enabled", .bool(item.state != .on)),
                                                 call("config/mcpServer/reload", [:])])
        case (.mcp, ID.login):
            return CodexRuntimePanelPlan(calls: [call("mcpServer/oauth/login", ["name": .string(item.id), "threadId": .string(threadID)])], next: .authorize)
        case (.model, ID.select):
            if item.id.hasPrefix("model:") { return CodexRuntimePanelPlan(change: .model(String(item.id.dropFirst("model:".count)))) }
            if item.id.hasPrefix("effort:") { return CodexRuntimePanelPlan(change: .effort(String(item.id.dropFirst("effort:".count)))) }
        case (.permissions, ID.select):
            if let preset = CodexRuntimePermissions(rawValue: item.id), preset != .fullAccess { return CodexRuntimePanelPlan(change: .permissions(preset)) }
        case (.review, ID.start):
            let target = try reviewTarget(item.id, input: request.input)
            return CodexRuntimePanelPlan(calls: [call("review/start", ["threadId": .string(threadID), "target": target, "delivery": "inline"])], next: .close(nil))
        case (.experimental, ID.toggle):
            let enabled = item.state != .on
            return CodexRuntimePanelPlan(calls: [configWrite("features.\(item.id)", .bool(enabled)),
                                                 call("experimentalFeature/enablement/set", ["enablement": .object([item.id: .bool(enabled)])])])
        case (.apps, ID.toggle):
            return CodexRuntimePanelPlan(calls: [configWrite("apps.\(item.id).enabled", .bool(item.state != .on))])
        default:
            break
        }
        throw unsupported
    }

    private static func call(_ method: String, _ params: RuntimeJSON) -> CodexRuntimePanelCall {
        CodexRuntimePanelCall(method: method, params: params)
    }

    private static func configWrite(_ keyPath: String, _ value: RuntimeJSON) -> CodexRuntimePanelCall {
        call("config/value/write", ["keyPath": .string(keyPath), "value": value, "mergeStrategy": "upsert"])
    }

    private static func item(_ id: String?, in panel: AgentPanel) throws -> AgentPanel.Item {
        guard let id, let item = panel.sections.lazy.flatMap(\.items).first(where: { $0.id == id }) else { throw unsupported }
        return item
    }

    private static func text(_ input: String?) throws -> String {
        let text = input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else { throw AgentRuntimeError.protocolError(String(localized: "Enter a value first.")) }
        return text
    }

    private static func reviewTarget(_ id: String, input: String?) throws -> RuntimeJSON {
        switch id {
        case "uncommittedChanges": ["type": "uncommittedChanges"]
        case "baseBranch": ["type": "baseBranch", "branch": .string(try text(input))]
        case "commit": ["type": "commit", "sha": .string(try text(input)), "title": nil]
        case "custom": ["type": "custom", "instructions": .string(try text(input))]
        default: throw unsupported
        }
    }

    private static let unsupported = AgentRuntimeError.protocolError(String(localized: "Codex can’t do this from here."))
}

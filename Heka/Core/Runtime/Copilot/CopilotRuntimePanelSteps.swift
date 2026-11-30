import Foundation

enum CopilotRuntimePanelStep: Equatable, Sendable {
    case call(String, [String: RuntimeJSON])
    case invoke(String, String)
    case prompt(String)
    case showTools(String)
    case browse(String?)
    case selectModel(String)
    case selectEffort(String)
    case refresh

    var changesOptions: Bool {
        switch self {
        case .call(let method, _): Self.optionMethods.contains(method)
        case .invoke, .selectModel, .selectEffort: true
        default: false
        }
    }

    private static let optionMethods: Set<String> = [
        "session.skills.enable", "session.skills.disable", "session.skills.reload", "session.agent.select", "session.agent.deselect",
        "session.agent.reload", "session.plugins.enable", "session.plugins.disable", "session.plugins.install", "session.plugins.uninstall",
        "session.plugins.update", "session.plugins.reload",
    ]

    static func plan(_ request: AgentPanelRequest) throws -> CopilotRuntimePanelStep {
        guard let kind = CopilotRuntimePanelKind(rawValue: request.panelID) else { throw unknown }
        if request.actionID == "refresh" { return .refresh }
        let item = request.itemID
        switch (kind, request.actionID) {
        case (.skills, "enable"), (.skills, "disable"):
            return .call("session.skills.\(request.actionID)", ["name": .string(try name(item, "skill"))])
        case (.skills, "use"):
            return .prompt("/" + (try name(item, "skill")))
        case (.skills, "reload"):
            return .call("session.skills.reload", [:])
        case (.skills, "add"):
            return .invoke("skills", "add " + (try input(request)))
        case (.mcp, "enable"), (.mcp, "disable"):
            return .call("session.mcp.\(request.actionID)", ["serverName": .string(try name(item, "server"))])
        case (.mcp, "restart"):
            return .call("session.mcp.restartServer", ["serverName": .string(try name(item, "server"))])
        case (.mcp, "tools"):
            return .showTools(try name(item, "server"))
        case (.mcp, "reload"):
            return .call("session.mcp.reload", [:])
        case (.plugin, "enable"), (.plugin, "disable"):
            return .call("session.plugins.\(request.actionID)", ["names": [.string(try name(item, "plugin"))]])
        case (.plugin, "update"), (.plugin, "uninstall"):
            return .call("session.plugins.\(request.actionID)", ["name": .string(try name(item, "plugin"))])
        case (.plugin, "browse"):
            return .browse(try name(item, "marketplace"))
        case (.plugin, "stop-browsing"):
            return .browse(nil)
        case (.plugin, "remove"):
            return .call("session.plugins.marketplaces.remove", ["name": .string(try name(item, "marketplace"))])
        case (.plugin, "install"):
            let source = item == nil ? try input(request) : try name(item, "available")
            return .call("session.plugins.install", ["source": .string(source)])
        case (.plugin, "add-marketplace"):
            return .call("session.plugins.marketplaces.add", ["source": .string(try input(request))])
        case (.plugin, "reload"):
            return .call("session.plugins.reload", [:])
        case (.agent, "select"):
            return .call("session.agent.select", ["name": .string(try name(item, "agent"))])
        case (.agent, "deselect"):
            return .call("session.agent.deselect", [:])
        case (.agent, "reload"):
            return .call("session.agent.reload", [:])
        case (.model, "select"):
            if let effort = CopilotRuntimePanels.name(in: item, prefix: "effort") { return .selectEffort(effort) }
            return .selectModel(try name(item, "model"))
        case (.tasks, "cancel"), (.tasks, "remove"):
            return .call("session.tasks.\(request.actionID)", ["id": .string(try name(item, "task"))])
        case (.tasks, "stop"):
            guard let id = Int(try name(item, "schedule")) else { throw unknown }
            return .call("session.schedule.stop", ["id": .number(Double(id))])
        case (.instructions, "reload"):
            return .call("session.instructions.reload", [:])
        case (.lsp, "enable"), (.lsp, "disable"):
            return .call("session.lsp.set", ["serverId": .string(try name(item, "lsp")), "enabled": .bool(request.actionID == "enable")])
        case (.lsp, "reload"):
            return .call("session.lsp.list", ["force": true])
        case (.session, "rename"):
            return .call("session.name.set", ["name": .string(try input(request))])
        case (.permissions, "reset"):
            return .call("session.permissions.resetSessionApprovals", ["includeLocation": true])
        case (.chronicle, "run"):
            return .invoke(kind.rawValue, try name(item, "option"))
        case (.chronicle, "run-with"):
            let arguments = request.input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .invoke(kind.rawValue, [try name(item, "option"), arguments].filter { !$0.isEmpty }.joined(separator: " "))
        default:
            throw unknown
        }
    }

    private static func name(_ itemID: String?, _ prefix: String) throws -> String {
        guard let name = CopilotRuntimePanels.name(in: itemID, prefix: prefix) else { throw unknown }
        return name
    }

    private static func input(_ request: AgentPanelRequest) throws -> String {
        guard let text = request.input?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw AgentRuntimeError.protocolError(String(localized: "Enter a value first."))
        }
        return text
    }

    private static var unknown: AgentRuntimeError {
        AgentRuntimeError.protocolError(String(localized: "Copilot doesn’t support this action."))
    }
}

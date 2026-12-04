import Foundation

extension OpenCodeRuntime {
    func openPanel(_ invocation: RuntimeSlashInvocation) async throws -> AgentPanel? {
        guard !catalog.claims(invocation.name), let kind = OpenCodeRuntimePanel(command: invocation.name) else { return nil }
        let sessionID = try activeSession()
        do {
            return try await open(kind, arguments: invocation.arguments, sessionID: sessionID)
        } catch {
            throw Self.runtimeError(error)
        }
    }

    func performPanel(_ request: AgentPanelRequest) async throws -> AgentPanelOutcome {
        guard let kind = OpenCodeRuntimePanel(rawValue: request.panelID) else {
            throw AgentRuntimeError.protocolError(String(localized: "OpenCode doesn’t offer this panel."))
        }
        let sessionID = try activeSession()
        do {
            return try await perform(kind, request, sessionID: sessionID)
        } catch {
            throw Self.runtimeError(error)
        }
    }

    private var location: [URLQueryItem] { OpenCodeRuntimePanelCall.location(directory) }

    private func open(_ kind: OpenCodeRuntimePanel, arguments: String, sessionID: String) async throws -> AgentPanel {
        switch kind {
        case .undo, .redo:
            var notice: String?
            var failure: String?
            do {
                notice = kind == .undo ? try await undo(sessionID) : try await redo(sessionID)
            } catch AgentRuntimeError.protocolError(let message) {
                failure = message
            }
            var panel = try await timeline(kind, sessionID: sessionID, notice: notice)
            panel.error = failure
            return panel
        case .rename where !arguments.isEmpty:
            try await rename(sessionID, to: arguments)
            return try await panel(kind, sessionID: sessionID)
        case .btw where !arguments.isEmpty:
            return try await ask(arguments, sessionID: sessionID)
        default:
            return try await panel(kind, sessionID: sessionID)
        }
    }

    private func panel(_ kind: OpenCodeRuntimePanel, sessionID: String) async throws -> AgentPanel {
        let id = kind.rawValue
        switch kind {
        case .agents:
            async let list = call("GET", "/api/agent", query: location)
            let session = try await call("GET", "/api/session/\(sessionID)")
            return OpenCodeRuntimePanels.agents(try await list, current: session["data"]?["agent"]?.string, id: id)
        case .models:
            return OpenCodeRuntimePanels.models(current, id: id)
        case .variants:
            return OpenCodeRuntimePanels.variants(current, id: id)
        case .skills:
            return OpenCodeRuntimePanels.skills(try await call("GET", "/api/skill", query: location), usable: Set(catalog.skills.keys), id: id)
        case .mcps:
            return OpenCodeRuntimePanels.mcps(try await call("GET", "/api/mcp", query: location), id: id)
        case .plugins:
            return OpenCodeRuntimePanels.plugins(try await call("GET", "/api/plugin", query: location), id: id)
        case .permissions:
            let session = try await call("GET", "/api/session/\(sessionID)")
            return OpenCodeRuntimePanels.permissions(session: session, saved: try await saved(for: session), id: id)
        case .timeline, .undo, .redo:
            return try await timeline(kind, sessionID: sessionID, notice: nil)
        case .diff:
            return OpenCodeRuntimePanels.diff(try await diff(sessionID), id: id)
        case .rename:
            return OpenCodeRuntimePanels.rename(try await call("GET", "/api/session/\(sessionID)"), id: id)
        case .usage:
            return try await usage(sessionID, id: id)
        case .stats:
            return OpenCodeRuntimePanels.stats(try await call("GET", "/api/experimental/session/stats"), id: id)
        case .status:
            return try await status(id: id)
        case .reload:
            return OpenCodeRuntimePanels.reload(id: id)
        case .btw:
            return OpenCodeRuntimePanels.sideQuestion(question: nil, answer: nil, id: id)
        }
    }

    private func perform(_ kind: OpenCodeRuntimePanel, _ request: AgentPanelRequest, sessionID: String) async throws -> AgentPanelOutcome {
        switch (kind, request.actionID) {
        case (.agents, "select"):
            let item = try require(request.itemID)
            let list = try await call("GET", "/api/agent", query: location)
            guard (list["data"]?.array ?? []).contains(where: { $0["id"]?.string == item && $0["mode"]?.string != "subagent" }) else { throw Self.unknownItem }
            _ = try await call("POST", "/api/session/\(sessionID)/agent", body: ["agent": .string(item)])
            adopt(mode: item)
        case (.models, "select"):
            let item = try require(request.itemID)
            guard current.choices.contains(where: { $0.id == item }) else { throw Self.unknownItem }
            let supported = current.models.first { $0.id == item }?.efforts ?? []
            try await select(model: item, variant: current.effort.flatMap { supported.contains($0) ? $0 : nil }, in: sessionID)
        case (.variants, "select"):
            let item = try require(request.itemID)
            guard let model = current.currentModel, item == OpenCodeRuntimePanels.defaultVariant || model.efforts.contains(item) else { throw Self.unknownItem }
            try await select(model: model.id, variant: item == OpenCodeRuntimePanels.defaultVariant ? nil : item, in: sessionID)
        case (.skills, "use"):
            let item = try require(request.itemID)
            guard let name = catalog.skills.first(where: { $0.value == item })?.key else { throw Self.unknownItem }
            let text = request.input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .prompt(text.isEmpty ? "/" + name : "/" + name + " " + text)
        case (.mcps, let action):
            let item = try require(request.itemID)
            let list = try await call("GET", "/api/mcp", query: location)
            guard (list["data"]?.array ?? []).contains(where: { $0["name"]?.string == item }),
                  let calls = OpenCodeRuntimePanelCall.mcp(action, server: item, directory: directory) else { throw Self.unknownItem }
            for step in calls { _ = try await run(step) }
        case (.plugins, "check"):
            let checked = try await call("POST", "/api/plugin/check", query: location, body: [:])
            return .panel(OpenCodeRuntimePanels.plugins(checked, id: kind.rawValue))
        case (.plugins, "update"):
            let item = try require(request.itemID)
            let list = try await call("GET", "/api/plugin", query: location)
            guard let plugin = (list["data"]?.array ?? []).first(where: { OpenCodeRuntimePanels.pluginKey($0) == item }),
                  let target = plugin["source"]?["target"]?.string else { throw Self.unknownItem }
            _ = try await call("POST", "/api/plugin/update", query: location, body: ["targets": [.string(target)]])
        case (.permissions, "revoke"):
            let item = try require(request.itemID)
            let session = try await call("GET", "/api/session/\(sessionID)")
            if item.hasPrefix("saved:") {
                let known = try await saved(for: session)?["data"]?.array ?? []
                guard known.contains(where: { "saved:" + ($0["id"]?.string ?? "") == item }) else { throw Self.unknownItem }
            }
            guard let step = OpenCodeRuntimePanelCall.revoke(item, session: session, sessionID: sessionID) else { throw Self.unknownItem }
            _ = try await run(step)
        case (.timeline, "revert"), (.undo, "revert"), (.redo, "revert"):
            let item = try require(request.itemID)
            let messages = try await allMessages(sessionID)
            guard OpenCodeRuntimePanels.userMessages(messages).contains(where: { $0["id"]?.string == item }) else { throw Self.unknownItem }
            try await revert(sessionID, to: item)
        case (.timeline, "undo"), (.undo, "undo"), (.redo, "undo"):
            return .panel(try await timeline(kind, sessionID: sessionID, notice: try await undo(sessionID)))
        case (.timeline, "redo"), (.undo, "redo"), (.redo, "redo"):
            return .panel(try await timeline(kind, sessionID: sessionID, notice: try await redo(sessionID)))
        case (.rename, "rename"):
            let title = request.input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { throw AgentRuntimeError.protocolError(String(localized: "Enter a title.")) }
            try await rename(sessionID, to: title)
        case (.status, "reload"), (.reload, "reload"):
            _ = try await call("POST", "/api/location/reload", query: location)
            scheduleCatalogRefresh(after: .zero)
            if kind == .reload { return .close(notice: String(localized: "OpenCode reloaded its configuration.")) }
        case (.btw, "ask"):
            let question = request.input?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !question.isEmpty else { throw AgentRuntimeError.protocolError(String(localized: "Enter a question.")) }
            return .panel(try await ask(question, sessionID: sessionID))
        default:
            throw AgentRuntimeError.protocolError(String(localized: "OpenCode doesn’t offer this action."))
        }
        return .panel(try await panel(kind, sessionID: sessionID))
    }

    private static var unknownItem: AgentRuntimeError {
        .protocolError(String(localized: "This item is no longer available. Close the panel and open it again."))
    }

    private func require(_ itemID: String?) throws -> String {
        guard let itemID, !itemID.isEmpty else { throw Self.unknownItem }
        return itemID
    }

    private func run(_ step: OpenCodeRuntimePanelCall) async throws -> RuntimeJSON {
        try await call(step.method, step.path, query: step.query, body: step.body)
    }

    private func saved(for session: RuntimeJSON) async throws -> RuntimeJSON? {
        guard let project = session["data"]?["projectID"]?.string else { return nil }
        return try await call("GET", "/api/permission/saved", query: [URLQueryItem(name: "projectID", value: project)])
    }

    private func timeline(_ kind: OpenCodeRuntimePanel, sessionID: String, notice: String?) async throws -> AgentPanel {
        async let messages = allMessages(sessionID)
        let session = try await call("GET", "/api/session/\(sessionID)")
        return OpenCodeRuntimePanels.timeline(try await messages, session: session, id: kind.rawValue, notice: notice)
    }

    private func undo(_ sessionID: String) async throws -> String {
        let session = try await call("GET", "/api/session/\(sessionID)")
        let messages = try await allMessages(sessionID)
        guard let target = OpenCodeRuntimePanels.undoTarget(messages, boundary: OpenCodeRuntimePanels.revertBoundary(session)) else {
            throw AgentRuntimeError.protocolError(String(localized: "Nothing to undo."))
        }
        try await revert(sessionID, to: target)
        let text = messages.first { $0["id"]?.string == target }?["text"]?.string ?? ""
        let line = text.split(separator: "\n", maxSplits: 1).first.map { String($0.prefix(120)) } ?? ""
        return String(localized: "Undid “\(line)”.")
    }

    private func revert(_ sessionID: String, to messageID: String) async throws {
        if mapper.isInTurn {
            _ = try await call("POST", "/api/session/\(sessionID)/interrupt")
            _ = try await call("POST", "/api/experimental/session/\(sessionID)/wait")
        }
        _ = try await call("POST", "/api/session/\(sessionID)/revert/stage", body: ["messageID": .string(messageID)])
    }

    private func redo(_ sessionID: String) async throws -> String {
        let session = try await call("GET", "/api/session/\(sessionID)")
        guard OpenCodeRuntimePanels.revertBoundary(session) != nil else {
            throw AgentRuntimeError.protocolError(String(localized: "Nothing to redo."))
        }
        _ = try await call("DELETE", "/api/session/\(sessionID)/revert")
        return String(localized: "Brought the undone messages back.")
    }

    private func rename(_ sessionID: String, to title: String) async throws {
        _ = try await call("PATCH", "/api/session/\(sessionID)", body: ["title": .string(title)])
    }

    private func diff(_ sessionID: String) async throws -> RuntimeJSON {
        let users = OpenCodeRuntimePanels.userMessages(try await allMessages(sessionID)).compactMap { $0["id"]?.string }
        guard let first = users.first, let last = users.last else { return ["data": []] }
        return try await call("GET", "/api/session/\(sessionID)/diff", query: [URLQueryItem(name: "from", value: first), URLQueryItem(name: "to", value: last)])
    }

    private func usage(_ sessionID: String, id: String) async throws -> AgentPanel {
        async let models = try? call("GET", "/api/model", query: location)
        async let limits = try? call("GET", "/api/experimental/usage/limits", query: location)
        let session = try await call("GET", "/api/session/\(sessionID)")
        let selected = OpenCodeRuntimeOptions.identifier(of: session["data"]?["model"]) ?? current.currentModel?.id
        let model = await models?["data"]?.array?.first { OpenCodeRuntimeOptions.identifier(of: $0) == selected }
        return OpenCodeRuntimePanels.usage(session: session, model: model, limits: await limits, id: id)
    }

    private func status(id: String) async throws -> AgentPanel {
        let endpoint = try await server.connect()
        async let providers = try? call("GET", "/api/provider", query: location)
        async let servers = try? call("GET", "/api/mcp", query: location)
        async let plugins = try? call("GET", "/api/plugin", query: location)
        let status = OpenCodeRuntimePanels.Status(version: endpoint.version, address: endpoint.url.absoluteString, isShared: endpoint.isShared,
                                                  directory: directory, providers: await providers, servers: await servers, plugins: await plugins)
        return OpenCodeRuntimePanels.status(status, id: id)
    }

    private func ask(_ question: String, sessionID: String) async throws -> AgentPanel {
        let reply = try await call("POST", "/api/session/\(sessionID)/generate", body: ["prompt": .string(question)])
        let answer = reply["data"]?["text"]?.string ?? ""
        return OpenCodeRuntimePanels.sideQuestion(question: question,
                                                  answer: answer.isEmpty ? String(localized: "OpenCode returned an empty answer.") : answer,
                                                  id: OpenCodeRuntimePanel.btw.rawValue)
    }
}

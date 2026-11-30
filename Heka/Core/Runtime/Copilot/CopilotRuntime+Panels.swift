import Foundation

extension CopilotRuntime {
    func openPanel(_ invocation: RuntimeSlashInvocation) async throws -> AgentPanel? {
        let sessionID = try activeSession()
        guard let kind = CopilotRuntimePanelKind(invocation) else { return nil }
        var state = CopilotRuntimePanelState()
        if kind == .chronicle {
            let result = try await call("session.commands.invoke", ["name": .string(kind.rawValue)], in: sessionID)
            guard result["kind"]?.string == "select-subcommand" else { return nil }
            state.subcommands = result
        }
        let opened = try await load(kind, state: state, in: sessionID)
        openedPanel = (kind, state)
        return opened
    }

    func performPanel(_ request: AgentPanelRequest) async throws -> AgentPanelOutcome {
        let sessionID = try activeSession()
        guard var open = openedPanel, open.kind.rawValue == request.panelID else {
            throw AgentRuntimeError.protocolError(String(localized: "This panel is no longer open."))
        }
        let step = try CopilotRuntimePanelStep.plan(request)
        open.state.message = nil
        switch step {
        case .call(let method, let params):
            open.state.message = CopilotRuntimePanels.notice(from: try await call(method, params, in: sessionID))
        case .invoke(let name, let input):
            let result = try await call("session.commands.invoke", ["name": .string(name), "input": .string(input)], in: sessionID)
            switch CopilotRuntimeOptions.outcome(of: result) {
            case .prompt(let prompt):
                openedPanel = nil
                try await deliverPanelPrompt(prompt)
                return .close(notice: nil)
            case .result(let text):
                open.state.message = text.isEmpty ? nil : text
            case .modelChanged:
                break
            case .unsupported where result["kind"]?.string == "select-subcommand":
                open.state.subcommands = result
            case .unsupported:
                open.state.message = String(localized: "This Copilot command only works in Copilot’s own terminal interface.")
            }
        case .prompt(let text):
            openedPanel = nil
            return .prompt(text)
        case .showTools(let server):
            open.state.tools[server] = try await call("session.mcp.listTools", ["serverName": .string(server)], in: sessionID)["tools"]?.array ?? []
        case .browse(let marketplace):
            open.state.marketplace = marketplace
            open.state.marketplacePlugins = []
            if let marketplace {
                open.state.marketplacePlugins = try await call("session.plugins.marketplaces.browse", ["name": .string(marketplace)], in: sessionID)["plugins"]?.array ?? []
            }
        case .selectModel(let model):
            try await setOptions(model: model, effort: nil)
        case .selectEffort(let effort):
            try await setOptions(model: nil, effort: effort)
        case .refresh:
            break
        }
        if step.changesOptions { await refreshNativeOptions() }
        let refreshed = try await load(open.kind, state: open.state, in: sessionID)
        openedPanel = open
        return .panel(refreshed)
    }

    private func load(_ kind: CopilotRuntimePanelKind, state: CopilotRuntimePanelState, in sessionID: String) async throws -> AgentPanel {
        switch kind {
        case .skills:
            return CopilotRuntimePanels.skills(try await call("session.skills.list", in: sessionID), state: state)
        case .mcp:
            let configured = try await call("session.mcp.listConfigured", in: sessionID)
            return CopilotRuntimePanels.mcp(configured: configured, live: try? await call("session.mcp.list", in: sessionID), state: state)
        case .plugin:
            let plugins = try await call("session.plugins.list", in: sessionID)
            let marketplaces = (try? await call("session.plugins.marketplaces.list", in: sessionID)) ?? .null
            return CopilotRuntimePanels.plugins(plugins, marketplaces: marketplaces, state: state)
        case .agent:
            let agents = try await call("session.agent.list", in: sessionID)
            return CopilotRuntimePanels.agents(agents, current: try await call("session.agent.getCurrent", in: sessionID))
        case .model:
            if nativeOptions.models.isEmpty { await refreshNativeOptions() }
            return CopilotRuntimePanels.model(nativeOptions)
        case .context:
            return try await context(in: sessionID)
        case .usage:
            let metrics = try await call("session.usage.getMetrics", in: sessionID)
            return CopilotRuntimePanels.usage(metrics, quota: try? await call("session.quota.get", in: sessionID))
        case .tasks:
            let tasks = try await call("session.tasks.list", in: sessionID)
            return CopilotRuntimePanels.tasks(tasks, schedules: try? await call("session.schedule.list", in: sessionID))
        case .instructions:
            return CopilotRuntimePanels.instructions(try await call("session.instructions.getSources", in: sessionID))
        case .lsp:
            return CopilotRuntimePanels.languageServers(try await call("session.lsp.list", in: sessionID))
        case .session:
            let name = try await call("session.name.get", in: sessionID)
            return CopilotRuntimePanels.session(id: sessionID, directory: workingDirectory, name: name,
                                                plan: try? await call("session.plan.read", in: sessionID))
        case .permissions:
            let mode = try await call("session.permissions.getMode", in: sessionID)
            return CopilotRuntimePanels.permissions(mode: mode, allowAll: try? await call("session.permissions.getAllowAll", in: sessionID),
                                                    paths: try? await call("session.permissions.paths.list", in: sessionID))
        case .chronicle:
            return CopilotRuntimePanels.subcommands(state.subcommands ?? .null, panelID: kind.rawValue, state: state)
        }
    }

    private func context(in sessionID: String) async throws -> AgentPanel {
        let model = (try? await call("session.model.getCurrent", in: sessionID))?["modelId"]?.string ?? nativeOptions.model
        if let models = try? await call("models.list", in: nil),
           let parameters = CopilotRuntimePanels.contextParameters(model: model, in: models),
           let info = try? await call("session.metadata.contextInfo", parameters, in: sessionID), info["contextInfo"]?.object != nil {
            return CopilotRuntimePanels.context(info, fallback: nil)
        }
        let text = try? await call("session.commands.invoke", ["name": "context"], in: sessionID)["text"]?.string
        return CopilotRuntimePanels.context(nil, fallback: text)
    }

    private func call(_ method: String, _ params: [String: RuntimeJSON] = [:], in sessionID: String?) async throws -> RuntimeJSON {
        var params = params
        if let sessionID { params["sessionId"] = .string(sessionID) }
        do {
            return try await rpc(method, .object(params))
        } catch let error as RuntimeRPCError {
            throw AgentRuntimeError.protocolError(CopilotRuntimePanels.readable(error.message))
        }
    }
}

import Foundation

actor CodexRuntime: AgentRuntime {
    private struct PromptedTurn: Sendable {
        let id: String
        let text: String
    }

    nonisolated let provider = SessionChatSource.codex
    nonisolated let capabilities: AgentRuntimeCapabilities = [.liveAttach, .steer, .sessionApproval, .questions]
    nonisolated let events: AsyncStream<AgentRuntimeEvent>

    private let continuation: AsyncStream<AgentRuntimeEvent>.Continuation
    private let server: CodexRuntimeServer
    private var approvalPolicy: String
    private var sandbox: String
    private var mapper = CodexRuntimeMapper()
    private var threadID: String?
    private var model: String?
    private var effort: String?
    private var directory: String?
    private var current = NativeAgentOptions()
    private var skills: [CodexRuntimeSkill] = []
    private var isLoaded = false
    private var isStopped = false
    private var consumer: Task<Void, Never>?
    private var sending: Task<Void, Error>?
    private var lastTurn: PromptedTurn?
    private var panels: [String: AgentPanel] = [:]
    private var tokenUsage: RuntimeJSON?
    private var overridesPermissions = false

    init(server: CodexRuntimeServer = .shared, approvalPolicy: String = "on-request", sandbox: String = "workspace-write") {
        self.server = server
        self.approvalPolicy = approvalPolicy
        self.sandbox = sandbox
        (events, continuation) = AsyncStream<AgentRuntimeEvent>.makeStream(bufferingPolicy: .unbounded)
    }

    func start(_ request: AgentRuntimeStart) async throws -> String {
        if let threadID { return threadID }
        guard !isStopped else { throw AgentRuntimeError.exited(nil) }
        model = request.model
        effort = request.effort
        directory = request.directory
        if let preset = request.mode.flatMap(CodexRuntimePermissions.init(rawValue:)) {
            approvalPolicy = preset.approvalPolicy
            sandbox = preset.sandbox
        } else if request.skipsPermissions {
            approvalPolicy = "never"
            sandbox = "danger-full-access"
        }
        try await server.prepare()
        guard !isStopped else { throw AgentRuntimeError.exited(nil) }
        if let resume = request.resume { return try await resumeThread(resume) }
        var params: RuntimeJSON = ["cwd": .string(request.directory), "approvalPolicy": .string(approvalPolicy), "sandbox": .string(sandbox)]
        if let model { params = params.setting("model", .string(model)) }
        let result = try await server.request("thread/start", params)
        guard let id = result["thread"]?["id"]?.string else { throw Self.unreadable }
        guard !isStopped else {
            await release(id)
            throw AgentRuntimeError.exited(nil)
        }
        let inbox = await server.subscribe(id)
        threadID = id
        isLoaded = true
        adoptSettings(result)
        yield(.sessionStarted(id: id))
        consume(inbox)
        loadOptions()
        return id
    }

    func send(_ text: String) async throws {
        try await serialized { runtime in try await runtime.deliver(text) }
    }

    func setOptions(model: String?, effort: String?) async throws {
        guard threadID != nil, !isStopped else { throw AgentRuntimeError.notStarted }
        if let model {
            self.model = model
            current.model = model
        }
        if let effort {
            self.effort = effort
            current.effort = effort
        }
        publishOptions()
    }

    func setMode(_ id: String) async throws {
        guard threadID != nil, !isStopped else { throw AgentRuntimeError.notStarted }
        guard let preset = CodexRuntimePermissions(rawValue: id) else { throw AgentRuntimeError.unknownMode(id) }
        guard preset != .fullAccess || CodexRuntimePermissions(sandbox: sandbox) == .fullAccess else {
            throw AgentRuntimeError.protocolError(String(localized: "Full access can only be chosen when the session starts."))
        }
        apply(.permissions(preset))
    }

    func openPanel(_ invocation: RuntimeSlashInvocation) async throws -> AgentPanel? {
        guard let kind = CodexRuntimePanelKind(command: invocation.name) else { return nil }
        guard let threadID, !isStopped else { throw AgentRuntimeError.notStarted }
        return try await showPanel(kind, threadID: threadID, arguments: invocation.arguments)
    }

    func performPanel(_ request: AgentPanelRequest) async throws -> AgentPanelOutcome {
        guard let threadID, !isStopped else { throw AgentRuntimeError.notStarted }
        guard let shown = panels[request.panelID], let kind = CodexRuntimePanelKind(rawValue: shown.id) else {
            throw AgentRuntimeError.protocolError(String(localized: "This panel is no longer open."))
        }
        let plan = try CodexRuntimePanelPlan.plan(for: request, in: shown, threadID: threadID)
        if !isLoaded, !plan.calls.isEmpty { try await load(threadID) }
        var result = RuntimeJSON.null
        for call in plan.calls { result = try await rpc(call.method, call.params) }
        apply(plan.change)
        switch plan.next {
        case .close(let notice):
            panels[shown.id] = nil
            return .close(notice: notice)
        case .prompt(let text):
            panels[shown.id] = nil
            return .prompt(text)
        case .refresh:
            return .panel(try await showPanel(kind, threadID: threadID, forceReload: plan.change == .reload))
        case .authorize:
            var panel = try await showPanel(kind, threadID: threadID)
            if let url = result["authorizationUrl"]?.string {
                panel.message = String(localized: "Open this link in your browser to sign in, then reload: \(url)")
                panels[panel.id] = panel
            }
            return .panel(panel)
        }
    }

    func interrupt() async throws {
        guard let threadID, let turnID = mapper.turnID, !isStopped else { return }
        _ = try await server.request("turn/interrupt", ["threadId": .string(threadID), "turnId": .string(turnID)])
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        let reply = try mapper.reply(to: approvalID, with: response)
        reply.events.forEach(yield)
        if let result = reply.result { try await server.respond(to: reply.requestID, result: result) }
    }

    func terminal() async -> AgentRuntimeTerminal? {
        guard let threadID, !isStopped, mapper.hasHistory, let address = await server.address else { return nil }
        return AgentRuntimeTerminal(command: [address.executable.path, "resume", threadID, "--remote", address.remote])
    }

    func stop() async {
        guard !isStopped else { return }
        isStopped = true
        consumer?.cancel()
        for approvalID in mapper.pendingApprovals {
            try? await respond(to: approvalID, with: .decision(.cancel))
        }
        if let threadID {
            if let turnID = mapper.turnID {
                _ = try? await server.requestIfConnected("turn/interrupt", ["threadId": .string(threadID), "turnId": .string(turnID)])
            }
            await release(threadID)
        }
        continuation.finish()
    }

    private func release(_ threadID: String) async {
        await server.unsubscribe(threadID)
        _ = try? await server.requestIfConnected("thread/unsubscribe", ["threadId": .string(threadID)])
    }

    private func serialized(_ operation: @escaping @Sendable (CodexRuntime) async throws -> Void) async throws {
        let previous = sending
        let next = Task {
            _ = await previous?.result
            try await operation(self)
        }
        sending = next
        try await next.value
    }

    private func deliver(_ text: String) async throws {
        guard let threadID, !isStopped else { throw AgentRuntimeError.notStarted }
        if let invocation = RuntimeSlashInvocation(text), invocation.name == CodexRuntimePanels.compactCommand, invocation.arguments.isEmpty {
            return try await compact(threadID)
        }
        if let turnID = mapper.turnID {
            do {
                _ = try await server.request("turn/steer", ["threadId": .string(threadID), "input": Self.input(text), "expectedTurnId": .string(turnID)])
                return
            } catch is RuntimeRPCError where mapper.turnID == nil {}
        }
        try await startTurn(threadID, text: text)
    }

    private func resumeThread(_ id: String) async throws -> String {
        let inbox = await server.subscribe(id)
        do {
            try await load(id)
            let turns = try await history(of: id)
            guard !isStopped else { throw AgentRuntimeError.exited(nil) }
            threadID = id
            yield(.sessionStarted(id: id))
            yield(.history(mapper.history(turns)))
        } catch {
            await release(id)
            throw error
        }
        consume(inbox)
        loadOptions()
        return id
    }

    private func adoptSettings(_ result: RuntimeJSON) {
        current.model = model ?? result["model"]?.string
        current.effort = effort ?? result["reasoningEffort"]?.string
    }

    private func loadOptions() {
        Task { await refreshOptions() }
    }

    private func refreshOptions() async {
        var models: [NativeAgentModel] = []
        var cursor: String?
        repeat {
            var params: RuntimeJSON = ["includeHidden": false]
            if let cursor { params = params.setting("cursor", .string(cursor)) }
            guard let page = try? await server.request("model/list", params) else { break }
            models += CodexRuntimeOptions.models(in: page)
            cursor = page["nextCursor"]?.string
        } while cursor != nil
        let cwds: RuntimeJSON = directory.map { [.string($0)] } ?? []
        if let list = try? await server.request("skills/list", ["cwds": cwds]) { skills = CodexRuntimeOptions.skills(in: list) }
        let version = await server.version
        guard !isStopped else { return }
        current.version = version
        current.models = models
        current.commands = CodexRuntimePanels.commands(skills: skills)
        publishOptions()
    }

    private func showPanel(_ kind: CodexRuntimePanelKind, threadID: String, arguments: String = "", forceReload: Bool = false) async throws -> AgentPanel {
        if !isLoaded, kind.needsLoadedThread { try await load(threadID) }
        let panel = try await loadPanel(kind, threadID: threadID, arguments: arguments, forceReload: forceReload)
        panels = [panel.id: panel]
        return panel
    }

    private func loadPanel(_ kind: CodexRuntimePanelKind, threadID: String, arguments: String, forceReload: Bool) async throws -> AgentPanel {
        let thread = RuntimeJSON.string(threadID)
        let cwds: RuntimeJSON = directory.map { [.string($0)] } ?? []
        let cwd: RuntimeJSON = directory.map { .string($0) } ?? nil
        switch kind {
        case .skills:
            let list = try await rpc("skills/list", ["cwds": cwds, "forceReload": .bool(forceReload)])
            skills = CodexRuntimeOptions.skills(in: list)
            current.commands = CodexRuntimePanels.commands(skills: skills)
            publishOptions()
            return CodexRuntimePanels.skills(list)
        case .mcp:
            let servers = try await pages("mcpServerStatus/list", ["detail": "toolsAndAuthOnly", "threadId": thread])
            let config = try? await rpc("config/read", ["cwd": cwd])
            return CodexRuntimePanels.mcp(servers, configured: config?["config"]?["mcp_servers"])
        case .model:
            return CodexRuntimePanels.model(current)
        case .permissions:
            return CodexRuntimePanels.permissions(CodexRuntimePermissions(sandbox: sandbox))
        case .review:
            return CodexRuntimePanels.review()
        case .rename:
            let read = try? await rpc("thread/read", ["threadId": thread])
            return CodexRuntimePanels.rename(read?["thread"], suggestion: arguments)
        case .goal:
            return CodexRuntimePanels.goal(try await rpc("thread/goal/get", ["threadId": thread])["goal"])
        case .status:
            let account = try? await rpc("account/read", ["refreshToken": false])
            let limits = try? await rpc("account/rateLimits/read", ["excludeResetCreditDetails": true])
            return CodexRuntimePanels.status(CodexRuntimeStatus(
                threadID: threadID, directory: directory, model: current.currentModel?.id ?? model, effort: current.shownEffort,
                permissions: CodexRuntimePermissions(sandbox: sandbox), tokenUsage: tokenUsage,
                planType: account?["account"]?["planType"]?.string, rateLimits: limits))
        case .usage:
            let limits = try? await rpc("account/rateLimits/read", ["excludeResetCreditDetails": true])
            let usage = try? await rpc("account/usage/read", [:])
            return CodexRuntimePanels.usage(rateLimits: limits, usage: usage)
        case .experimental:
            return CodexRuntimePanels.experimental(try await pages("experimentalFeature/list", ["threadId": thread]))
        case .plugins:
            return CodexRuntimePanels.plugins(try await rpc("plugin/installed", ["cwds": cwds]))
        case .apps:
            return CodexRuntimePanels.apps(try await pages("app/list", ["threadId": thread]))
        case .hooks:
            return CodexRuntimePanels.hooks(try await rpc("hooks/list", ["cwds": cwds]))
        case .debugConfig:
            return CodexRuntimePanels.debugConfig(try await rpc("config/read", ["includeLayers": true, "cwd": cwd]))
        }
    }

    private func apply(_ change: CodexRuntimePanelPlan.Change) {
        switch change {
        case .none, .reload:
            return
        case .model(let id):
            current = current.selecting(model: id)
            model = id
            effort = current.effort
        case .effort(let level):
            current = current.selecting(effort: level)
            effort = level
        case .permissions(let preset):
            approvalPolicy = preset.approvalPolicy
            sandbox = preset.sandbox
            overridesPermissions = true
        }
        publishOptions()
    }

    private func pages(_ method: String, _ params: RuntimeJSON) async throws -> [RuntimeJSON] {
        var items: [RuntimeJSON] = []
        var cursor: String?
        repeat {
            let page = try await rpc(method, cursor.map { params.setting("cursor", .string($0)) } ?? params)
            items += page["data"]?.array ?? []
            cursor = page["nextCursor"]?.string
        } while cursor != nil
        return items
    }

    private func rpc(_ method: String, _ params: RuntimeJSON) async throws -> RuntimeJSON {
        do {
            return try await server.request(method, params)
        } catch let error as RuntimeRPCError {
            throw AgentRuntimeError.protocolError(error.message)
        }
    }

    private func compact(_ threadID: String) async throws {
        guard mapper.turnID == nil else { throw AgentRuntimeError.busy }
        if !isLoaded { try await load(threadID) }
        _ = try await rpc("thread/compact/start", ["threadId": .string(threadID)])
    }

    private func publishOptions() {
        guard !current.models.isEmpty || !current.commands.isEmpty else { return }
        let permissions = CodexRuntimePermissions(sandbox: sandbox)
        current.modes = CodexRuntimeOptions.modes(current: permissions)
        current.mode = permissions.rawValue
        yield(.nativeOptions(current))
    }

    private func load(_ id: String) async throws {
        var params: RuntimeJSON = ["threadId": .string(id), "excludeTurns": true,
                                   "approvalPolicy": .string(approvalPolicy), "sandbox": .string(sandbox)]
        if let model { params = params.setting("model", .string(model)) }
        let result = try await server.request("thread/resume", params)
        adoptSettings(result)
        isLoaded = true
    }

    private func history(of id: String) async throws -> [RuntimeJSON] {
        var turns: [RuntimeJSON] = []
        var cursor: String?
        repeat {
            var params: RuntimeJSON = ["threadId": .string(id), "itemsView": "full", "sortDirection": "asc", "limit": 50]
            if let cursor { params = params.setting("cursor", .string(cursor)) }
            let page = try await server.request("thread/turns/list", params)
            turns += page["data"]?.array ?? []
            cursor = page["nextCursor"]?.string
        } while cursor != nil
        return turns
    }

    private func startTurn(_ threadID: String, text: String) async throws {
        if !isLoaded { try await load(threadID) }
        let params = Self.turnParams(threadID: threadID, input: CodexRuntimeOptions.input(for: text, skills: skills), model: model, effort: effort,
                                     permissions: overridesPermissions ? CodexRuntimePermissions(sandbox: sandbox) : nil)
        let result: RuntimeJSON
        do {
            result = try await server.request("turn/start", params)
        } catch let error as RuntimeRPCError where Self.isUnloaded(error) {
            try await load(threadID)
            result = try await server.request("turn/start", params)
        }
        guard let turnID = result["turn"]?["id"]?.string else { return }
        mapper.expectTurn(turnID)
        lastTurn = PromptedTurn(id: turnID, text: text)
    }

    static func turnParams(threadID: String, input: RuntimeJSON, model: String?, effort: String?, permissions: CodexRuntimePermissions?) -> RuntimeJSON {
        var params: RuntimeJSON = ["threadId": .string(threadID), "input": input]
        if let model { params = params.setting("model", .string(model)) }
        if let effort { params = params.setting("effort", .string(effort)) }
        if let permissions {
            params = params.setting("approvalPolicy", .string(permissions.approvalPolicy)).setting("sandboxPolicy", permissions.sandboxPolicy)
        }
        return params
    }

    static func isUnloaded(_ error: RuntimeRPCError) -> Bool {
        let message = error.message.lowercased()
        return ["thread not found", "thread not loaded", "no rollout found"].contains { message.contains($0) }
    }

    private static func input(_ text: String) -> RuntimeJSON {
        [["type": "text", "text": .string(text), "text_elements": []]]
    }

    private func consume(_ inbox: AsyncStream<CodexRuntimeInbound>) {
        consumer = Task { [weak self] in
            for await inbound in inbox { await self?.handle(inbound) }
        }
    }

    private func handle(_ inbound: CodexRuntimeInbound) async {
        guard !isStopped else { return }
        switch inbound {
        case .message(let message):
            if case .notification("thread/closed", _) = message { isLoaded = false }
            if case .notification("thread/tokenUsage/updated", let params) = message, let usage = params["tokenUsage"] { tokenUsage = usage }
            mapper.map(message).forEach(yield)
            if let failure = mapper.takeUnavailableModel() { await recover(from: failure) }
        case .closed(let error):
            isStopped = true
            mapper.interruptedByExit(error).forEach(yield)
            yield(.exited(error: error))
            continuation.finish()
        }
    }

    private func recover(from failure: CodexRuntimeMapper.UnavailableModel) async {
        let failed = AgentRuntimeEvent.turnEnded(id: failure.turnID, outcome: .failed, error: failure.error)
        guard let name = await fallBackToDefaultModel() else { return yield(failed) }
        yield(.notice(String(localized: "Codex switched to \(name): the model in its settings is not available.")))
        guard let prompt = lastTurn, prompt.id == failure.turnID, let threadID, !isStopped else { return yield(failed) }
        lastTurn = nil
        mapper.hideEcho(of: prompt.text)
        do {
            try await serialized { runtime in try await runtime.startTurn(threadID, text: prompt.text) }
        } catch {
            yield(.turnEnded(id: failure.turnID, outcome: .failed, error: error.localizedDescription))
        }
    }

    private func fallBackToDefaultModel() async -> String? {
        guard let list = try? await server.request("model/list", ["includeHidden": false]),
              let fallback = list["data"]?.array?.first(where: { $0["isDefault"]?.bool == true }),
              let slug = fallback["model"]?.string ?? fallback["id"]?.string, slug != model else { return nil }
        model = slug
        current.model = slug
        if let effort, let efforts = fallback["supportedReasoningEfforts"]?.array?.compactMap({ $0["reasoningEffort"]?.string }), !efforts.contains(effort) {
            self.effort = nil
            current.effort = fallback["defaultReasoningEffort"]?.string
        }
        publishOptions()
        return fallback["displayName"]?.string ?? slug
    }

    private func yield(_ event: AgentRuntimeEvent) {
        continuation.yield(event)
    }

    private static let unreadable = AgentRuntimeError.protocolError(String(localized: "The agent sent an unreadable message."))
}

private extension RuntimeJSON {
    func setting(_ key: String, _ value: RuntimeJSON) -> RuntimeJSON {
        var object = self.object ?? [:]
        object[key] = value
        return .object(object)
    }
}

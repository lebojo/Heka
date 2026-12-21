import Foundation

actor CopilotRuntime: AgentRuntime {
    private enum Pending: Sendable {
        case permission
        case question(choices: [String], reply: QuestionReply)
    }

    private enum QuestionReply: Sendable {
        case event
        case request(RuntimeJSON)
    }

    nonisolated let provider = SessionChatSource.copilot
    nonisolated let capabilities: AgentRuntimeCapabilities = [.steer, .sessionApproval, .questions]
    nonisolated let events: AsyncStream<AgentRuntimeEvent>
    private let continuation: AsyncStream<AgentRuntimeEvent>.Continuation
    private let server: CopilotRuntimeServer
    private var sessionID: String?
    private var mapper = CopilotRuntimeMapper()
    private var pending: [String: Pending] = [:]
    private var listener: Task<Void, Never>?
    private var finished = false
    private var stopped = false
    private var approvesAll = false
    private var current = NativeAgentOptions()
    private var serverCommands: Set<String> = []
    private var directory: String?
    var openedPanel: (kind: CopilotRuntimePanelKind, state: CopilotRuntimePanelState)?

    init(server: CopilotRuntimeServer = .shared) {
        self.server = server
        (events, continuation) = AsyncStream<AgentRuntimeEvent>.makeStream(bufferingPolicy: .unbounded)
    }

    func start(_ request: AgentRuntimeStart) async throws -> String {
        guard !stopped else { throw AgentRuntimeError.exited(nil) }
        guard sessionID == nil, !finished else { throw AgentRuntimeError.protocolError(String(localized: "This Copilot session has already started.")) }
        approvesAll = request.skipsPermissions
        directory = request.directory
        let id = if let resumed = request.resume { try await resume(resumed, request) } else { try await create(request) }
        if let mode = request.mode, !mode.isEmpty { try? await apply(mode: mode, in: id) }
        return id
    }

    func send(_ text: String) async throws {
        guard let sessionID, !finished else { throw AgentRuntimeError.notStarted }
        if let invocation = RuntimeSlashInvocation(text), current.commands.contains(where: { $0.name == invocation.name }) {
            guard serverCommands.contains(invocation.name) else {
                continuation.yield(.notice(String(localized: "This Copilot command opens a panel in the chat.")))
                return settleWithoutTurn()
            }
            return try await run(invocation, in: sessionID)
        }
        try await deliver(text, to: sessionID)
    }

    var nativeOptions: NativeAgentOptions { current }

    var workingDirectory: String? { directory }

    func activeSession() throws -> String {
        guard let sessionID, !finished else { throw AgentRuntimeError.notStarted }
        return sessionID
    }

    func rpc(_ method: String, _ params: RuntimeJSON) async throws -> RuntimeJSON {
        try await server.request(method, params)
    }

    func deliverPanelPrompt(_ prompt: String) async throws {
        try await deliver(prompt, to: activeSession())
    }

    func refreshNativeOptions() async {
        if let sessionID { await refreshOptions(of: sessionID) }
    }

    private func deliver(_ text: String, to sessionID: String) async throws {
        var params: [String: RuntimeJSON] = ["sessionId": .string(sessionID), "prompt": .string(text)]
        if mapper.isInTurn { params["mode"] = "immediate" }
        _ = try await server.request("session.send", .object(params))
    }

    func setOptions(model: String?, effort: String?) async throws {
        guard let sessionID, !finished else { throw AgentRuntimeError.notStarted }
        if let model {
            var params: [String: RuntimeJSON] = ["sessionId": .string(sessionID), "modelId": .string(model)]
            if let effort { params["reasoningEffort"] = .string(effort) }
            let reply = try await server.request("session.model.switchTo", .object(params))
            current.model = model
            if let effort { current.effort = effort }
            CopilotRuntimeOptions.adopt(current: reply["modelState"], into: &current)
        } else if let effort {
            let reply = try await server.request("session.model.setReasoningEffort", ["sessionId": .string(sessionID), "reasoningEffort": .string(effort)])
            current.effort = reply["reasoningEffort"]?.string ?? effort
        }
        publishOptions()
    }

    func setMode(_ id: String) async throws {
        guard let sessionID, !finished else { throw AgentRuntimeError.notStarted }
        guard CopilotRuntimeOptions.modes.contains(where: { $0.id == id }) else { throw AgentRuntimeError.unknownMode(id) }
        try await apply(mode: id, in: sessionID)
    }

    private func apply(mode id: String, in sessionID: String) async throws {
        _ = try await server.request("session.mode.set", ["sessionId": .string(sessionID), "mode": .string(id)])
        current.mode = id
        publishOptions()
    }

    private func run(_ invocation: RuntimeSlashInvocation, in sessionID: String) async throws {
        var params: [String: RuntimeJSON] = ["sessionId": .string(sessionID), "name": .string(invocation.name)]
        if !invocation.arguments.isEmpty { params["input"] = .string(invocation.arguments) }
        let result = try await server.request("session.commands.invoke", .object(params))
        switch CopilotRuntimeOptions.outcome(of: result) {
        case .prompt(let prompt):
            try await deliver(prompt, to: sessionID)
        case .result(let text):
            if !text.isEmpty { continuation.yield(.commandResult(command: invocation.name, text: text)) }
            settleWithoutTurn()
        case .modelChanged:
            await refreshOptions(of: sessionID)
            settleWithoutTurn()
        case .unsupported:
            continuation.yield(.notice(String(localized: "This Copilot command only works in Copilot’s own terminal interface.")))
            settleWithoutTurn()
        }
    }

    private func settleWithoutTurn() {
        if !mapper.isInTurn { continuation.yield(.idle) }
    }

    private func refreshOptions(of sessionID: String) async {
        current.version = await server.handshake?.version
        if let list = try? await server.request("models.list", [:]) { current.models = CopilotRuntimeOptions.models(in: list) }
        CopilotRuntimeOptions.adopt(current: try? await server.request("session.model.getCurrent", ["sessionId": .string(sessionID)]), into: &current)
        if let mode = try? await server.request("session.mode.get", ["sessionId": .string(sessionID)]), let id = mode.string {
            current.modes = CopilotRuntimeOptions.modes
            current.mode = id
        }
        if let list = try? await server.request("session.commands.list", ["sessionId": .string(sessionID)]) {
            let listed = CopilotRuntimeOptions.commands(in: list)
            serverCommands = Set(listed.map(\.name))
            current.commands = CopilotRuntimePanelKind.commands(adding: listed)
        }
        publishOptions()
    }

    private func publishOptions() {
        guard !finished, !current.models.isEmpty || !current.commands.isEmpty else { return }
        continuation.yield(.nativeOptions(current))
    }

    func interrupt() async throws {
        guard let sessionID, !finished else { throw AgentRuntimeError.notStarted }
        _ = try await server.request("session.abort", ["sessionId": .string(sessionID)])
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        guard let sessionID, let request = pending.removeValue(forKey: approvalID) else { throw AgentRuntimeError.unknownApproval }
        do {
            let accepted = try await reply(to: request, id: approvalID, sessionID: sessionID, with: response)
            continuation.yield(.approvalResolved(id: approvalID))
            if !accepted { throw AgentRuntimeError.unknownApproval }
        } catch let error as RuntimeRPCError {
            pending[approvalID] = request
            throw AgentRuntimeError.protocolError(error.message)
        }
    }

    nonisolated func terminal() async -> AgentRuntimeTerminal? { nil }

    func stop() async {
        stopped = true
        guard !finished else { return }
        if let sessionID {
            if mapper.isInTurn { _ = try? await server.request("session.abort", ["sessionId": .string(sessionID)]) }
            _ = try? await server.request("session.detach", ["sessionId": .string(sessionID)])
            await server.unsubscribe(sessionID)
        }
        finish(error: nil)
    }

    private func create(_ request: AgentRuntimeStart) async throws -> String {
        let reply = try await server.request("session.create", .object(Self.options(for: request, workingDirectory: try agentDirectory(for: request))))
        guard let id = reply["sessionId"]?.string else {
            throw AgentRuntimeError.protocolError(String(localized: "GitHub Copilot did not return a session."))
        }
        guard !stopped else {
            _ = try? await server.request("session.detach", ["sessionId": .string(id)])
            throw AgentRuntimeError.exited(nil)
        }
        let stream = await server.subscribe(id)
        begin(id, listening: stream)
        return id
    }

    private func agentDirectory(for request: AgentRuntimeStart) throws -> String {
        guard let path = server.launcher.agentPath(forHost: request.directory) else {
            throw AgentRuntimeError.protocolError(String(localized: "This folder isn’t visible inside the environment."))
        }
        return path
    }

    private func resume(_ id: String, _ request: AgentRuntimeStart) async throws -> String {
        try await server.connect()
        try await server.ensureAvailable(id)
        let stream = await server.subscribe(id)
        do {
            var params = Self.options(for: request, workingDirectory: try agentDirectory(for: request))
            params["sessionId"] = .string(id)
            _ = try await server.request("session.resume", .object(params))
            let history = try await server.request("session.getMessages", ["sessionId": .string(id)])
            guard !stopped else {
                _ = try? await server.request("session.detach", ["sessionId": .string(id)])
                throw AgentRuntimeError.exited(nil)
            }
            begin(id, listening: stream, history: history["events"]?.array ?? [])
            return id
        } catch {
            await server.unsubscribe(id)
            throw error
        }
    }

    private func begin(_ id: String, listening stream: AsyncStream<CopilotRuntimeServer.Delivery>, history: [RuntimeJSON] = []) {
        sessionID = id
        continuation.yield(.sessionStarted(id: id))
        forward(history.flatMap { mapper.map($0, replaying: true) }, asHistory: true)
        listener = Task { [weak self] in
            for await delivery in stream { await self?.handle(delivery) }
        }
        Task { await refreshOptions(of: id) }
    }

    private func handle(_ delivery: CopilotRuntimeServer.Delivery) {
        guard !finished else { return }
        switch delivery {
        case .event(let event):
            forward(mapper.map(event))
            if event["type"]?.string == "session.mode_changed", let mode = event["data"]?["newMode"]?.string, !current.modes.isEmpty, current.mode != mode {
                current.mode = mode
                publishOptions()
            }
            if event["type"]?.string == "session.model_change", CopilotRuntimeOptions.adopt(modelChange: event["data"] ?? .null, into: &current) {
                publishOptions()
            }
        case .userInput(let requestID, let params):
            receiveQuestion(params, requestID: requestID)
        case .closed(let error):
            forward(mapper.connectionClosed(error))
            finish(error: error ?? String(localized: "GitHub Copilot stopped."))
        }
    }

    private func receiveQuestion(_ params: RuntimeJSON, requestID: RuntimeJSON) {
        guard let approval = CopilotRuntimeApprovals.question(from: params, fallbackID: "input:\(requestID.compactText)") else { return }
        let isKnown = pending[approval.id] != nil
        pending[approval.id] = .question(choices: approval.choices, reply: .request(requestID))
        if !isKnown { continuation.yield(.approvalRequested(approval)) }
    }

    private func forward(_ mapped: [AgentRuntimeEvent], asHistory: Bool = false) {
        var kept: [AgentRuntimeEvent] = []
        for event in mapped {
            switch event {
            case .approvalRequested(let approval) where approvesAll && approval.kind != .question:
                approve(approval.id)
                continue
            case .approvalRequested(let approval):
                guard pending[approval.id] == nil else { continue }
                pending[approval.id] = approval.kind == .question ? .question(choices: approval.choices, reply: .event) : .permission
            case .approvalResolved(let id):
                guard pending.removeValue(forKey: id) != nil else { continue }
            default:
                break
            }
            kept.append(event)
        }
        if asHistory { continuation.yield(.history(kept)) } else { kept.forEach { continuation.yield($0) } }
    }

    private func approve(_ id: String) {
        guard let sessionID else { return }
        let server = server
        Task {
            _ = try? await server.request("session.permissions.handlePendingPermissionRequest",
                                          ["sessionId": .string(sessionID), "requestId": .string(id),
                                           "result": CopilotRuntimeApprovals.permissionResult(for: .decision(.allowForSession))])
        }
    }

    private func reply(to request: Pending, id: String, sessionID: String, with response: AgentApprovalResponse) async throws -> Bool {
        switch request {
        case .permission:
            let result = CopilotRuntimeApprovals.permissionResult(for: response)
            let reply = try await server.request("session.permissions.handlePendingPermissionRequest",
                                                 ["sessionId": .string(sessionID), "requestId": .string(id), "result": result])
            return reply["success"]?.bool ?? true
        case .question(let choices, .event):
            let answer = CopilotRuntimeApprovals.userInputResponse(for: response, choices: choices)
            let reply = try await server.request("session.ui.handlePendingUserInput",
                                                 ["sessionId": .string(sessionID), "requestId": .string(id), "response": answer])
            return reply["success"]?.bool ?? true
        case .question(let choices, .request(let requestID)):
            if case .decision = response {
                try await server.respond(to: requestID, error: RuntimeRPCError(code: -32000, message: "The user dismissed the question."))
            } else {
                try await server.respond(to: requestID, result: CopilotRuntimeApprovals.userInputResponse(for: response, choices: choices))
            }
            return true
        }
    }

    private func finish(error: String?) {
        guard !finished else { return }
        finished = true
        for id in pending.keys.sorted() { continuation.yield(.approvalResolved(id: id)) }
        pending = [:]
        continuation.yield(.exited(error: error))
        continuation.finish()
        listener?.cancel()
    }

    static func options(for request: AgentRuntimeStart, workingDirectory: String) -> [String: RuntimeJSON] {
        var options: [String: RuntimeJSON] = [
            "clientName": "heka",
            "workingDirectory": .string(workingDirectory),
            "events": ["streaming": true],
            "permissions": ["request": true],
            "interaction": ["requestUserInput": true],
            "enableConfigDiscovery": true,
        ]
        if let model = request.model, !model.isEmpty { options["model"] = .string(model) }
        if let effort = request.effort, !effort.isEmpty { options["inference"] = ["reasoningEffort": .string(effort)] }
        return options
    }
}

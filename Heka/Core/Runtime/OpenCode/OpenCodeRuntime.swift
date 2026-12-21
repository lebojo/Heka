import Foundation

enum OpenCodeRuntimeApprovalPolicy: Sendable {
    case openCodeDefaults
    case askBeforeCommandsAndEdits

    static let allowEverything: RuntimeJSON = ["action": "*", "resource": "*", "effect": "allow"]

    var rules: RuntimeJSON? {
        switch self {
        case .openCodeDefaults: nil
        case .askBeforeCommandsAndEdits:
            .array(["shell", "edit"].map { .object(["action": .string($0), "resource": "*", "effect": "ask"]) })
        }
    }

    func rules(skippingPermissions: Bool) -> [RuntimeJSON]? {
        guard skippingPermissions else { return rules?.array }
        return (rules?.array ?? []) + [Self.allowEverything]
    }
}

actor OpenCodeRuntime: AgentRuntime {
    nonisolated let provider = SessionChatSource.openCode
    nonisolated let capabilities: AgentRuntimeCapabilities = [.liveAttach, .steer, .sessionApproval, .questions]
    nonisolated let events: AsyncStream<AgentRuntimeEvent>
    private let continuation: AsyncStream<AgentRuntimeEvent>.Continuation
    let server: OpenCodeRuntimeServer
    private let policy: OpenCodeRuntimeApprovalPolicy
    private(set) var mapper = OpenCodeRuntimeMapper()
    private(set) var directory: String?
    private var subscription: UUID?
    private var listener: Task<Void, Never>?
    private var buffered: [RuntimeJSON] = []
    private var isSynchronizing = false
    private var connections = 0
    private var started = false
    private var finished = false
    private(set) var current = NativeAgentOptions()
    private(set) var catalog = OpenCodeRuntimeCatalog()
    private var catalogRefresh: Task<Void, Never>?

    static let historyPage = 200
    static let resyncWindow = 50

    init(server: OpenCodeRuntimeServer = .shared, policy: OpenCodeRuntimeApprovalPolicy = .openCodeDefaults) {
        self.server = server
        self.policy = policy
        (events, continuation) = AsyncStream<AgentRuntimeEvent>.makeStream(bufferingPolicy: .unbounded)
    }

    func start(_ request: AgentRuntimeStart) async throws -> String {
        guard !started, !finished else { throw AgentRuntimeError.protocolError(String(localized: "This OpenCode session has already started.")) }
        started = true
        let directory = request.directory.count > 1 && request.directory.hasSuffix("/") ? String(request.directory.dropLast()) : request.directory
        self.directory = directory
        let (subscription, signals) = try await server.subscribe()
        guard !finished else {
            await server.unsubscribe(subscription)
            throw AgentRuntimeError.exited(nil)
        }
        self.subscription = subscription
        isSynchronizing = true
        listener = Task { [weak self] in
            for await signal in signals { await self?.handle(signal) }
            await self?.finish(error: String(localized: "Heka lost the connection to OpenCode."))
        }
        do {
            let id = if let resumed = request.resume { try await resume(resumed, request) } else { try await create(request, in: directory) }
            guard !finished else {
                if request.resume == nil { _ = try? await call("DELETE", "/api/session/\(id)") }
                throw AgentRuntimeError.exited(nil)
            }
            mapper.sessionID = id
            continuation.yield(.sessionStarted(id: id))
            if request.resume != nil { try await synchronize(id, window: nil) }
            flushBuffer()
            scheduleCatalogRefresh(after: .zero)
            return id
        } catch {
            listener?.cancel()
            if self.subscription != nil {
                self.subscription = nil
                await server.unsubscribe(subscription)
            }
            throw Self.runtimeError(error)
        }
    }

    func send(_ text: String) async throws {
        let id = try activeSession()
        var body: [String: RuntimeJSON] = ["text": .string(text)]
        if mapper.isInTurn { body["delivery"] = "steer" }
        if let invocation = RuntimeSlashInvocation(text), invocation.name == OpenCodeRuntimePanel.compact.name, !catalog.claims(invocation.name) {
            _ = try await call("POST", "/api/session/\(id)/compact", body: [:])
            return
        }
        if let invocation = RuntimeSlashInvocation(text), catalog.commands.contains(invocation.name) {
            body["name"] = .string(invocation.name)
            body["text"] = .string(invocation.arguments)
            _ = try await call("POST", "/api/session/\(id)/command", body: .object(body))
            return
        }
        if let invocation = RuntimeSlashInvocation(text), let skill = catalog.skills[invocation.name] {
            body["skills"] = [["id": .string(skill)]]
        }
        _ = try await call("POST", "/api/session/\(id)/prompt", body: .object(body))
    }

    func setOptions(model: String?, effort: String?) async throws {
        let id = try activeSession()
        guard let target = model ?? current.model else { throw AgentRuntimeError.unknownModel(AgentModel.automatic.title) }
        let supported = current.models.first { $0.id == target }?.efforts ?? []
        let variant = effort ?? current.effort.flatMap { supported.contains($0) ? $0 : nil }
        try await select(model: target, variant: variant, in: id)
    }

    func setMode(_ id: String) async throws {
        let session = try activeSession()
        guard current.modes.contains(where: { $0.id == id }) else { throw AgentRuntimeError.unknownMode(id) }
        do {
            _ = try await call("POST", "/api/session/\(session)/agent", body: ["agent": .string(id)])
        } catch {
            throw Self.runtimeError(error)
        }
        adopt(mode: id)
    }

    func adopt(mode id: String) {
        current.mode = id
        publishOptions()
    }

    func select(model target: String, variant: String?, in id: String) async throws {
        let sent = variant ?? (current.model == target && current.effort != nil ? OpenCodeRuntimeOptions.defaultVariant : nil)
        guard let reference = OpenCodeRuntimeOptions.reference(for: target, variant: sent) else { throw AgentRuntimeError.unknownModel(target) }
        do {
            _ = try await call("POST", "/api/session/\(id)/model", body: ["model": reference])
        } catch {
            throw Self.runtimeError(error)
        }
        current.model = target
        current.effort = variant
        publishOptions()
    }

    func interrupt() async throws {
        let id = try activeSession()
        _ = try await call("POST", "/api/session/\(id)/interrupt")
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        let sessionID = try activeSession()
        guard let request = mapper.takePending(approvalID) else { throw AgentRuntimeError.unknownApproval }
        do {
            switch request {
            case .permission(let action, let save):
                try await replyToPermission(approvalID, action: action, save: save, sessionID: sessionID, with: response)
                continuation.yield(.approvalResolved(id: approvalID))
            case .form(let formID, let field):
                try await replyToForm(formID, field: field, approvalID: approvalID, sessionID: sessionID, with: response)
            }
        } catch let error as OpenCodeRuntimeServerError where error.status == 404 {
            continuation.yield(.approvalResolved(id: approvalID))
            throw AgentRuntimeError.unknownApproval
        } catch {
            mapper.restorePending(approvalID, request)
            throw Self.runtimeError(error)
        }
    }

    func terminal() async -> AgentRuntimeTerminal? {
        guard let id = mapper.sessionID, let directory, !finished, let attachment = await server.attachment() else { return nil }
        return AgentRuntimeTerminal(command: [attachment.executable, "--server", attachment.endpoint.url.absoluteString, "--session", id, directory],
                                    environment: ["OPENCODE_PASSWORD": attachment.endpoint.password])
    }

    func scheduleCatalogRefresh(after delay: Duration) {
        catalogRefresh?.cancel()
        catalogRefresh = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.refreshCatalog()
        }
    }

    private func refreshCatalog() async {
        guard let id = mapper.sessionID, !finished else { return }
        let location = directory.map { [URLQueryItem(name: "location[directory]", value: $0)] } ?? []
        let fallback = try? await call("GET", "/api/model/default", query: location)
        if let list = try? await call("GET", "/api/model", query: location) {
            current.models = OpenCodeRuntimeOptions.models(in: list, default: fallback?["data"])
        }
        let agents = try? await call("GET", "/api/agent", query: location)
        if agents != nil { current.modes = OpenCodeRuntimeOptions.modes(in: agents) }
        if let session = try? await call("GET", "/api/session/\(id)") {
            current.mode = session["data"]?["agent"]?.string ?? current.mode ?? current.modes.first?.id
            let reference = session["data"]?["model"]
            current.model = OpenCodeRuntimeOptions.identifier(of: reference) ?? current.model ?? current.models.first(where: \.isDefault)?.id
            if reference != nil { current.effort = OpenCodeRuntimeOptions.variant(of: reference) }
        }
        let commands = try? await call("GET", "/api/command", query: location)
        let skills = try? await call("GET", "/api/skill", query: location)
        if commands != nil || skills != nil {
            let found = OpenCodeRuntimeOptions.commands(commands, skills: skills)
            current.commands = found.0
            catalog = found.1
        }
        current.version = (try? await server.connect())?.version
        publishOptions()
        if current.models.isEmpty { scheduleCatalogRefresh(after: .seconds(2)) }
    }

    private func publishOptions() {
        guard !finished, !current.models.isEmpty || !current.commands.isEmpty else { return }
        continuation.yield(.nativeOptions(current))
    }

    func stop() async {
        guard !finished else { return }
        if let id = mapper.sessionID, mapper.isInTurn { _ = try? await call("POST", "/api/session/\(id)/interrupt") }
        finish(error: nil)
    }

    private func create(_ request: AgentRuntimeStart, in directory: String) async throws -> String {
        let reply = try await call("POST", "/api/session", body: Self.sessionBody(for: request, in: directory, policy: policy))
        guard let id = reply["data"]?["id"]?.string else {
            throw AgentRuntimeError.protocolError(String(localized: "OpenCode did not return a session."))
        }
        return id
    }

    static func sessionBody(for request: AgentRuntimeStart, in directory: String, policy: OpenCodeRuntimeApprovalPolicy) -> RuntimeJSON {
        var body: [String: RuntimeJSON] = ["location": ["directory": .string(directory)]]
        if let model = request.model, let reference = OpenCodeRuntimeOptions.reference(for: model, variant: request.effort) { body["model"] = reference }
        if let mode = request.mode, !mode.isEmpty { body["agent"] = .string(mode) }
        if let rules = policy.rules(skippingPermissions: request.skipsPermissions) { body["permissions"] = .array(rules) }
        return .object(body)
    }

    private func resume(_ id: String, _ request: AgentRuntimeStart) async throws -> String {
        let session = try await call("GET", "/api/session/\(id)")
        guard session["data"]?["id"]?.string == id else {
            throw AgentRuntimeError.protocolError(String(localized: "OpenCode could not find this session."))
        }
        if let mode = request.mode, !mode.isEmpty, session["data"]?["agent"]?.string != mode {
            _ = try? await call("POST", "/api/session/\(id)/agent", body: ["agent": .string(mode)])
        }
        let current = session["data"]?["permissions"]?.array ?? []
        let kept = request.skipsPermissions ? current : current.filter { $0 != OpenCodeRuntimeApprovalPolicy.allowEverything }
        let missing = (policy.rules(skippingPermissions: request.skipsPermissions) ?? []).filter { !kept.contains($0) }
        if kept != current || !missing.isEmpty {
            _ = try await call("PATCH", "/api/session/\(id)", body: ["permissions": .array(kept + missing)])
        }
        return id
    }

    private func synchronize(_ id: String, window: Int?) async throws {
        isSynchronizing = true
        let messages = if let window { try await latestMessages(id, count: window) } else { try await allMessages(id) }
        continuation.yield(.history(mapper.history(messages)))
        let active = try await call("GET", "/api/session/active")
        let running = active["data"]?[id]?["type"]?.string == "running"
        let outcome = running ? nil : try await call("GET", "/api/session/\(id)")["data"]?["outcome"]?.string
        let lastIdle = messages.last { $0["type"]?.string == "idle" }
        forward(mapper.reconcile(running: running, outcome: outcome ?? lastIdle?["outcome"]?.string,
                                 error: lastIdle?["error"]?["message"]?.string))
        let permissions = try await call("GET", "/api/session/\(id)/permission")["data"]?.array ?? []
        let forms = try await call("GET", "/api/session/\(id)/form")["data"]?.array ?? []
        forward(mapper.reconcile(permissions: permissions, forms: forms))
    }

    func allMessages(_ id: String) async throws -> [RuntimeJSON] {
        var messages: [RuntimeJSON] = []
        var query = [URLQueryItem(name: "order", value: "asc"), URLQueryItem(name: "limit", value: String(Self.historyPage))]
        while true {
            let page = try await call("GET", "/api/session/\(id)/message", query: query)
            let data = page["data"]?.array ?? []
            messages += data
            guard data.count >= Self.historyPage, let next = page["cursor"]?["next"]?.string else { return messages }
            query = [URLQueryItem(name: "cursor", value: next), URLQueryItem(name: "limit", value: String(Self.historyPage))]
        }
    }

    private func latestMessages(_ id: String, count: Int) async throws -> [RuntimeJSON] {
        let query = [URLQueryItem(name: "order", value: "desc"), URLQueryItem(name: "limit", value: String(count))]
        return (try await call("GET", "/api/session/\(id)/message", query: query)["data"]?.array ?? []).reversed()
    }

    private func handle(_ signal: OpenCodeRuntimeServer.Signal) async {
        guard !finished else { return }
        switch signal {
        case .connected:
            connections += 1
            guard connections > 1, let id = mapper.sessionID, !isSynchronizing else { return }
            do {
                try await synchronize(id, window: Self.resyncWindow)
                flushBuffer()
            } catch {
                flushBuffer()
                continuation.yield(.notice(Self.runtimeError(error).localizedDescription))
            }
        case .event(let event):
            if isSynchronizing { buffered.append(event) } else { receive(event) }
        case .lost(let message):
            finish(error: message)
        }
    }

    private func receive(_ event: RuntimeJSON) {
        if event["type"]?.string == "session.deleted", let id = mapper.sessionID, OpenCodeRuntimeMapper.eventSessionID(event) == id {
            finish(error: String(localized: "This OpenCode session was deleted."))
            return
        }
        switch event["type"]?.string {
        case "session.model.selected" where OpenCodeRuntimeMapper.eventSessionID(event) == mapper.sessionID:
            let reference = event["data"]?["model"]
            if let model = OpenCodeRuntimeOptions.identifier(of: reference) {
                current.model = model
                current.effort = OpenCodeRuntimeOptions.variant(of: reference)
                publishOptions()
            }
        case "model.updated":
            scheduleCatalogRefresh(after: .seconds(1))
        default:
            break
        }
        forward(mapper.map(event))
    }

    private func flushBuffer() {
        isSynchronizing = false
        let events = buffered
        buffered = []
        for event in events { receive(event) }
    }

    private func forward(_ mapped: [AgentRuntimeEvent]) {
        for event in mapped { continuation.yield(event) }
    }

    private func replyToPermission(_ id: String, action: String, save: [String], sessionID: String,
                                   with response: AgentApprovalResponse) async throws {
        if response == .decision(.allowForSession) {
            let session = try await call("GET", "/api/session/\(sessionID)")
            let rules = OpenCodeRuntimeApprovals.sessionRules(adding: action, save: save, to: session["data"]?["permissions"]?.array ?? [])
            _ = try await call("PATCH", "/api/session/\(sessionID)", body: ["permissions": rules])
        }
        _ = try await call("POST", "/api/session/\(sessionID)/permission/\(id)/reply", body: OpenCodeRuntimeApprovals.permissionReply(for: response))
    }

    private func replyToForm(_ formID: String, field: OpenCodeRuntimeFormField, approvalID: String, sessionID: String,
                             with response: AgentApprovalResponse) async throws {
        guard case .answer(let text) = response else {
            _ = try await call("DELETE", "/api/session/\(sessionID)/form/\(formID)")
            continuation.yield(.approvalResolved(id: approvalID))
            for id in mapper.forgetForm(formID) { continuation.yield(.approvalResolved(id: id)) }
            return
        }
        guard let answers = mapper.answer(formID, field: field, with: field.value(for: text)) else {
            continuation.yield(.approvalResolved(id: approvalID))
            return
        }
        do {
            _ = try await call("POST", "/api/session/\(sessionID)/form/\(formID)/reply", body: ["answer": .object(answers)])
        } catch {
            mapper.withdrawAnswer(formID, field: field, from: answers)
            throw error
        }
        continuation.yield(.approvalResolved(id: approvalID))
    }

    func call(_ method: String, _ path: String, query: [URLQueryItem] = [], body: RuntimeJSON? = nil) async throws -> RuntimeJSON {
        try await server.request(method, path, query: query, body: body)
    }

    func activeSession() throws -> String {
        guard let id = mapper.sessionID, !finished else { throw AgentRuntimeError.notStarted }
        return id
    }

    private func finish(error: String?) {
        guard !finished else { return }
        finished = true
        forward(mapper.clearPending())
        continuation.yield(.exited(error: error))
        continuation.finish()
        listener?.cancel()
        listener = nil
        catalogRefresh?.cancel()
        if let subscription {
            self.subscription = nil
            Task { [server] in await server.unsubscribe(subscription) }
        }
    }

    static func model(_ value: String?) -> RuntimeJSON? {
        guard let value, let slash = value.firstIndex(of: "/") else { return nil }
        let provider = String(value[..<slash]), model = String(value[value.index(after: slash)...])
        guard !provider.isEmpty, !model.isEmpty else { return nil }
        return ["providerID": .string(provider), "id": .string(model)]
    }

    static func runtimeError(_ error: Error) -> Error {
        switch error {
        case let error as AgentRuntimeError: error
        case let error as OpenCodeRuntimeServerError: AgentRuntimeError.protocolError(error.message)
        case let error as URLError: AgentRuntimeError.exited(error.localizedDescription)
        default: error
        }
    }
}

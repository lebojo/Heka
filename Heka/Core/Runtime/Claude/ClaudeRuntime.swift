import Foundation

actor ClaudeRuntime: AgentRuntime, McpAppRuntime {
    nonisolated let provider = SessionChatSource.claude
    nonisolated let capabilities: AgentRuntimeCapabilities = [.steer, .sessionApproval, .questions]
    nonisolated let events: AsyncStream<AgentRuntimeEvent>
    private let continuation: AsyncStream<AgentRuntimeEvent>.Continuation
    private let executableName: String
    private let initializeTimeout: Duration
    private let launcher: any RuntimeLauncher
    nonisolated let accountDirectory: String?
    private var process: RuntimeProcess?
    private var mapper = ClaudeRuntimeMapper()
    private var decoder = RuntimeFrameDecoder(framing: .lines)
    private var initialization: CheckedContinuation<Void, Error>?
    private var controls: [String: CheckedContinuation<RuntimeJSON?, Error>] = [:]
    private var models: [NativeAgentModel] = []
    private var commands: [NativeAgentCommand] = []
    private var chosenModel: String?
    private var permissionMode: String?
    private var allowsBypass = false
    private var reportedOptions: NativeAgentOptions?
    private var directory = ""
    private var configDirectory = ClaudeRuntimeHistory.configDirectory(environment: [:])
    private var initialized: RuntimeJSON?
    private var outputStyle: String?
    private var skillOverrides: [String: String] = [:]
    private var skillItems: [String: AgentPanel.Item] = [:]
    private var backgroundTasks: [RuntimeJSON] = []
    private var taskOutputs: [String: String] = [:]
    private var held: [AgentRuntimeEvent]? = []
    private var appIndex: McpAppToolIndex?
    private var appIndexFetch: Task<McpAppToolIndex?, Never>?
    private var appIndexRetryAfter: ContinuousClock.Instant?
    private var absentTools: Set<String> = []
    private var absentCheckedAt = ContinuousClock.now
    private var expiredControls: Set<String> = []
    private var unannotatedTools: [String: AgentRuntimeTool] = [:]
    private var viewApprovals: [String: CheckedContinuation<AgentApprovalResponse, Never>] = [:]
    private var nextRequest = 1
    private var stopping = false
    private var stopped = false
    private var exited = false

    static let initializeRequest = "req_1"
    static let maximumApprovalDetail = 2_000
    static let indexRetryDelay: Duration = .seconds(30)
    static let indexTimeout: Duration = .seconds(5)
    static let annotationTimeout: Duration = .seconds(8)
    static let maximumAbsentTools = 256
    static let absentLifetime: Duration = .seconds(60)
    static let resourceTimeout: Duration = .seconds(20)
    static let callTimeout: Duration = .seconds(120)

    init(executableName: String = "claude", initializeTimeout: Duration = .seconds(60), launcher: any RuntimeLauncher = HostRuntimeLauncher(),
         accountDirectory: String? = nil) {
        self.accountDirectory = accountDirectory
        self.executableName = executableName
        self.initializeTimeout = initializeTimeout
        self.launcher = launcher
        (events, continuation) = AsyncStream<AgentRuntimeEvent>.makeStream(bufferingPolicy: .unbounded)
    }

    static func arguments(for request: AgentRuntimeStart, sessionID: String) -> [String] {
        var arguments = ["--output-format", "stream-json", "--verbose", "--input-format", "stream-json",
                         "--permission-prompt-tool", "stdio", "--include-partial-messages"]
        let mode = request.mode ?? (request.skipsPermissions ? ClaudeRuntimeOptions.bypassMode : nil)
        if let mode { arguments += ["--permission-mode", mode] }
        if request.skipsPermissions, mode != ClaudeRuntimeOptions.bypassMode { arguments.append("--allow-dangerously-skip-permissions") }
        arguments += request.resume == nil ? ["--session-id", sessionID] : ["--resume", sessionID]
        if let model = request.model, !model.isEmpty, ![AgentModel.automatic.rawValue, ClaudeRuntimeOptions.defaultModel].contains(model) {
            arguments += ["--model", model]
        }
        if let effort = request.effort, !effort.isEmpty { arguments += ["--effort", effort] }
        return arguments
    }

    static let environment = ["CLAUDE_CODE_ENTRYPOINT": "sdk-ts", "NODE_OPTIONS": ""]

    func start(_ request: AgentRuntimeStart) async throws -> String {
        guard process == nil else { throw AgentRuntimeError.protocolError(String(localized: "This Claude Code session has already started.")) }
        try ensureNotStopped()
        let executable = try await launcher.resolve(executableName)
        try ensureNotStopped()
        let sessionID = request.resume ?? UUID().uuidString.lowercased()
        directory = request.directory
        configDirectory = accountDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? launcher.configDirectory("CLAUDE_CONFIG_DIR", default: ".claude", executable: executable)
        let history = request.resume.map {
            ClaudeRuntimeHistory.events(sessionID: $0, directory: launcher.agentPath(forHost: request.directory) ?? request.directory,
                                        configDirectory: configDirectory,
                                        read: { launcher.fileContents(atHostPath: $0.path, limit: ClaudeRuntimeHistory.guestLimit) })
        } ?? []
        let process = try await launcher.process(executable, arguments: Self.arguments(for: request, sessionID: sessionID),
                                                 directory: request.directory,
                                                 environment: Self.environment.merging(accountDirectory.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:]) { $1 })
        guard !stopped else {
            await launcher.stop(process)
            throw AgentRuntimeError.exited(nil)
        }
        self.process = process
        chosenModel = request.model
        permissionMode = request.mode ?? (request.skipsPermissions ? ClaudeRuntimeOptions.bypassMode : nil)
        allowsBypass = request.skipsPermissions || permissionMode == ClaudeRuntimeOptions.bypassMode
        mapper.adopt(sessionID: sessionID)
        listen(to: process)
        do {
            try await initialize(process)
            try ensureNotStopped()
        } catch {
            await launcher.stop(process)
            throw error
        }
        continuation.yield(.sessionStarted(id: sessionID))
        if !history.isEmpty { continuation.yield(.history(history)) }
        await refreshOptions(on: process)
        release()
        return sessionID
    }

    func send(_ text: String) async throws {
        let process = try runningProcess()
        try write(ClaudeRuntimeMessage.user(text), to: process)
        emit(mapper.beginTurn() + [.userMessage(id: UUID().uuidString, text: text)])
    }

    func interrupt() async throws {
        let process = try runningProcess()
        guard mapper.isTurnRunning else { return }
        mapper.requestInterrupt()
        try write(ClaudeRuntimeMessage.interrupt(requestID: requestID()), to: process)
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        let process = try runningProcess()
        if let waiter = viewApprovals.removeValue(forKey: approvalID) {
            waiter.resume(returning: response)
            emit([.approvalResolved(id: approvalID)])
            return
        }
        let reply = try mapper.respond(to: approvalID, with: response)
        try write(reply, to: process)
        emit([.approvalResolved(id: approvalID)])
    }

    func setOptions(model: String?, effort: String?) async throws {
        let process = try runningProcess()
        if let model {
            _ = try await control(ClaudeRuntimeMessage.setModel(model, requestID: requestID()), on: process)
            chosenModel = model
        }
        if let effort {
            _ = try await control(ClaudeRuntimeMessage.setEffort(effort, requestID: requestID()), on: process)
        }
        await refreshOptions(on: process)
    }

    func setMode(_ id: String) async throws {
        let process = try runningProcess()
        guard id != ClaudeRuntimeOptions.bypassMode || allowsBypass else { throw AgentRuntimeError.unknownMode(id) }
        _ = try await control(ClaudeRuntimeMessage.setPermissionMode(id, requestID: requestID()), on: process)
        permissionMode = id
        await refreshOptions(on: process)
    }

    nonisolated func terminal() async -> AgentRuntimeTerminal? { nil }

    func stop() async {
        stopped = true
        guard let process, !exited else { return }
        stopping = true
        if mapper.isTurnRunning {
            mapper.requestInterrupt()
            try? write(ClaudeRuntimeMessage.interrupt(requestID: requestID()), to: process)
            let deadline = ContinuousClock.now + .seconds(3)
            while mapper.isTurnRunning, !exited, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        }
        process.closeInput()
        let deadline = ContinuousClock.now + .seconds(3)
        while process.isRunning, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        await launcher.stop(process)
    }

    func openPanel(_ invocation: RuntimeSlashInvocation) async throws -> AgentPanel? {
        guard let kind = ClaudeRuntimePanelKind(invocation) else { return nil }
        return try await panel(kind, on: try runningProcess())
    }

    func performPanel(_ request: AgentPanelRequest) async throws -> AgentPanelOutcome {
        let action = try ClaudeRuntimePanelAction(request)
        if let prompt = action.prompt { return .prompt(prompt) }
        let process = try runningProcess()
        let notice = try await perform(action, on: process)
        guard let kind = ClaudeRuntimePanelKind(rawValue: request.panelID) else { return .close(notice: notice) }
        var panel = try await panel(kind, on: process)
        if let notice { panel.message = notice }
        return .panel(panel)
    }

    private func panel(_ kind: ClaudeRuntimePanelKind, on process: RuntimeProcess) async throws -> AgentPanel {
        switch kind {
        case .mcp:
            return ClaudeRuntimePanels.mcp(try await query(ClaudeRuntimeMessage.mcpStatus, on: process))
        case .skills:
            let context = try await query(ClaudeRuntimeMessage.contextSummary, on: process)
            let settings = try? await query(ClaudeRuntimeMessage.settings, on: process)
            let summaries = Dictionary(commands.map { ($0.name, $0.summary) }) { first, _ in first }
            let panel = ClaudeRuntimePanels.skills(context: context, settings: settings, overrides: skillOverrides,
                                                   summaries: summaries, remembered: skillItems)
            for item in panel.sections.flatMap(\.items) where item.state == .on { skillItems[item.id] = item }
            return panel
        case .context:
            return ClaudeRuntimeReports.context(try await query(ClaudeRuntimeMessage.fullContextUsage, on: process))
        case .usage:
            return ClaudeRuntimeReports.usage(try await query(ClaudeRuntimeMessage.usage, on: process))
        case .permissions:
            return ClaudeRuntimeReports.permissions(try await query(ClaudeRuntimeMessage.permissionRules, on: process))
        case .hooks:
            return ClaudeRuntimeReports.hooks(try await query(ClaudeRuntimeMessage.hooksListing, on: process))
        case .memory:
            let context = try await query(ClaudeRuntimeMessage.contextSummary, on: process)
            let paths = (context?["memoryFiles"]?.array ?? []).compactMap { $0["path"]?.string }
            let contents = Dictionary(paths.compactMap { path in
                launcher.hostPath(forAgent: path)
                    .flatMap { launcher.fileContents(atHostPath: $0, limit: ClaudeRuntimeDesktop.memoryLimit) }
                    .map { (path, ClaudeRuntimeDesktop.text(of: $0)) }
            }) { first, _ in first }
            return ClaudeRuntimePanels.memory(context, contents: contents)
        case .agents:
            let context = try? await query(ClaudeRuntimeMessage.contextSummary, on: process)
            return ClaudeRuntimePanels.agents(initialized?["agents"]?.array ?? [], context: context)
        case .outputStyle:
            return ClaudeRuntimePanels.outputStyles(initialized?["available_output_styles"]?.array?.compactMap(\.string) ?? [], current: outputStyle)
        case .status:
            let settings = try? await query(ClaudeRuntimeMessage.settings, on: process)
            let servers = try? await query(ClaudeRuntimeMessage.mcpStatus, on: process)
            let status = ClaudeRuntimeReports.Status(version: initialized?["claude_code_version"]?.string, sessionID: mapper.sessionID,
                                                     directory: directory, permissionMode: initialized?["current_permission_mode"]?.string,
                                                     outputStyle: outputStyle)
            return ClaudeRuntimeReports.status(status, settings: settings, servers: servers)
        case .tasks:
            return ClaudeRuntimePanels.tasks(backgroundTasks, outputs: taskOutputs)
        }
    }

    private func perform(_ action: ClaudeRuntimePanelAction, on process: RuntimeProcess) async throws -> String? {
        switch action {
        case .setSkill(let name, let enabled):
            var overrides = skillOverrides
            overrides[name] = enabled ? "on" : "off"
            _ = try await panelControl(action, overrides: overrides, on: process)
            skillOverrides = overrides
        case .selectStyle(let name):
            _ = try await panelControl(action, on: process)
            outputStyle = name
        case .authenticateServer(let name):
            let response = try await panelControl(action, on: process)
            guard let link = response?["authUrl"]?.string, let url = URL(string: link),
                  launcher.environmentID == nil || ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            await ClaudeRuntimeDesktop.open(url)
            return String(localized: "Finish signing in to \(name) in your browser.")
        case .showTaskOutput(let id):
            let output = try await panelControl(action, on: process)?["output"]?.string ?? ""
            taskOutputs[id] = output.isEmpty ? String(localized: "No output yet.") : output
        case .openFile(let path):
            if let host = launcher.hostPath(forAgent: path).flatMap({ launcher.confinedHostPath($0) }) { await openFile(URL(fileURLWithPath: host)) }
        case .revealFile(let path):
            if let host = launcher.hostPath(forAgent: path).flatMap({ launcher.confinedHostPath($0) }) { await ClaudeRuntimeDesktop.reveal(URL(fileURLWithPath: host)) }
        case .openUserMemory:
            try await openMemory(configDirectory.appendingPathComponent("CLAUDE.md"))
        case .openProjectMemory:
            try await openMemory(URL(fileURLWithPath: directory).appendingPathComponent("CLAUDE.md"))
        default:
            _ = try await panelControl(action, on: process)
        }
        return nil
    }

    private func openFile(_ url: URL) async {
        guard launcher.environmentID != nil else { return await ClaudeRuntimeDesktop.open(url) }
        await ClaudeRuntimeDesktop.openAsText(url)
    }

    private func openMemory(_ url: URL) async throws {
        guard launcher.environmentID != nil else { return try await ClaudeRuntimeDesktop.openCreating(url) }
        guard let confined = launcher.confinedHostPath(url.path) else { throw AgentRuntimeError.protocolError(String(localized: "This folder isn’t visible inside the environment.")) }
        let file = URL(fileURLWithPath: confined)
        try ClaudeRuntimeDesktop.createWithoutFollowing(file)
        await ClaudeRuntimeDesktop.openAsText(file)
    }

    private func panelControl(_ action: ClaudeRuntimePanelAction, overrides: [String: String]? = nil, on process: RuntimeProcess) async throws -> RuntimeJSON? {
        guard let request = ClaudeRuntimeMessage.panelRequest(action, skillOverrides: overrides ?? skillOverrides) else { return nil }
        return try await query(request, on: process)
    }

    private func query(_ request: RuntimeJSON, on process: RuntimeProcess, timeout: Duration? = nil) async throws -> RuntimeJSON? {
        try await control(ClaudeRuntimeMessage.control(request, requestID: requestID()), on: process, timeout: timeout)
    }

    private func initialize(_ process: RuntimeProcess) async throws {
        let timeout = initializeTimeout
        let watchdog = Task { [weak self] in
            try await Task.sleep(for: timeout)
            await self?.failInitialization(AgentRuntimeError.protocolError(String(localized: "Claude Code did not answer in time.")))
        }
        defer { watchdog.cancel() }
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            initialization = waiter
            do {
                try write(ClaudeRuntimeMessage.initialize(requestID: Self.initializeRequest), to: process)
            } catch {
                failInitialization(error)
            }
        }
    }

    private func refreshOptions(on process: RuntimeProcess) async {
        let settings = try? await control(ClaudeRuntimeMessage.getSettings(requestID: requestID()), on: process)
        let options = ClaudeRuntimeOptions.options(models: models, commands: commands, chosen: chosenModel, settings: settings,
                                                  mode: permissionMode, allowsBypass: allowsBypass)
        guard !options.models.isEmpty || !options.commands.isEmpty, options != reportedOptions else { return }
        reportedOptions = options
        emit([.nativeOptions(options)])
    }

    private func control(_ message: RuntimeJSON, on process: RuntimeProcess, timeout: Duration? = nil) async throws -> RuntimeJSON? {
        guard !exited else { throw AgentRuntimeError.exited(process.termination?.diagnostic) }
        guard let requestID = message["request_id"]?.string else { return nil }
        let watchdog = timeout.map { limit in
            Task { [weak self] in
                try await Task.sleep(for: limit)
                await self?.expireControl(requestID)
            }
        }
        defer { watchdog?.cancel() }
        return try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<RuntimeJSON?, Error>) in
            controls[requestID] = waiter
            do {
                try write(message, to: process)
            } catch {
                controls.removeValue(forKey: requestID)?.resume(throwing: error)
            }
        }
    }

    private func expireControl(_ requestID: String) {
        guard let waiter = controls.removeValue(forKey: requestID) else { return }
        if expiredControls.count >= Self.maximumAbsentTools { expiredControls = [] }
        expiredControls.insert(requestID)
        waiter.resume(throwing: AgentRuntimeError.protocolError(String(localized: "Claude Code did not answer in time.")))
    }

    private func failInitialization(_ error: Error) {
        initialization?.resume(throwing: error)
        initialization = nil
    }

    private func listen(to process: RuntimeProcess) {
        let output = process.output
        Task { [weak self] in
            for await chunk in output {
                guard let self else { return }
                await self.receive(chunk)
            }
            await self?.finish(process)
        }
    }

    private func receive(_ chunk: Data) {
        let frames: [Data]
        do {
            frames = try decoder.append(chunk)
        } catch {
            continuation.yield(.notice(String(localized: "Claude Code sent an unreadable message.")))
            decoder = RuntimeFrameDecoder(framing: .lines)
            return
        }
        for frame in frames {
            guard let line = try? RuntimeJSON(data: frame) else { continue }
            mapper.consume(line).forEach(handle)
        }
    }

    private func handle(_ output: ClaudeRuntimeOutput) {
        switch output {
        case .event(.tool(let tool)) where tool.state == .completed && tool.name.hasPrefix(ClaudeRuntimeMapper.mcpToolPrefix):
            annotate(tool)
        case .event(let event):
            emit([event])
        case .controlResponse(let requestID, let error, let response) where requestID == Self.initializeRequest:
            if let error { failInitialization(AgentRuntimeError.protocolError(error)) } else {
                models = ClaudeRuntimeOptions.models(in: response)
                commands = ClaudeRuntimePanelKind.marking(ClaudeRuntimeOptions.commands(in: response))
                initialized = response
                permissionMode = ClaudeRuntimeOptions.mode(in: response) ?? permissionMode
                outputStyle = response?["output_style"]?.string
                initialization?.resume()
                initialization = nil
            }
        case .controlResponse(let requestID, let error, let response):
            if let waiter = controls.removeValue(forKey: requestID) {
                if let error { waiter.resume(throwing: AgentRuntimeError.protocolError(error)) } else { waiter.resume(returning: response) }
            } else if let error, expiredControls.remove(requestID) == nil {
                emit([.notice(error)])
            }
        case .backgroundTasks(let tasks):
            backgroundTasks = tasks
            let running = Set(tasks.compactMap { $0["task_id"]?.string })
            taskOutputs = taskOutputs.filter { running.contains($0.key) }
        case .commandsChanged(let line):
            commands = ClaudeRuntimePanelKind.marking(ClaudeRuntimeOptions.commands(in: line))
            guard let process, held == nil, !exited else { return }
            Task { await self.refreshOptions(on: process) }
        case .permissionMode(let mode):
            guard mode != permissionMode else { return }
            permissionMode = mode
            guard var options = reportedOptions, held == nil, !exited else { return }
            options.mode = mode
            reportedOptions = options
            emit([.nativeOptions(options)])
        case .reply(let reply):
            guard let process else { return }
            try? write(reply, to: process)
        case .unsupportedRequest(let requestID, let subtype):
            guard let process else { return }
            try? write(ClaudeRuntimeMessage.unsupported(requestID: requestID, subtype: subtype), to: process)
        }
    }

    private func finish(_ process: RuntimeProcess) async {
        viewApprovals.keys.forEach(cancelViewApproval)
        flushUnannotatedTools()
        let deadline = ContinuousClock.now + .seconds(2)
        while process.termination == nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        exited = true
        let termination = process.termination
        let diagnostic = termination.flatMap { $0.diagnostic.isEmpty ? nil : $0.diagnostic }
        let failure = stopping || termination?.status == 0 ? nil
            : diagnostic ?? String(localized: "Claude Code exited with status \(termination?.status ?? -1).")
        failInitialization(AgentRuntimeError.exited(diagnostic))
        let waiting = controls.values
        controls = [:]
        waiting.forEach { $0.resume(throwing: AgentRuntimeError.exited(diagnostic)) }
        emit(mapper.processEnded(stopping: stopping, error: failure) + [.exited(error: failure)])
        release()
        continuation.finish()
    }

    func loadApp(_ app: McpAppReference) async throws -> McpAppDocument {
        let process = try runningProcess()
        guard McpAppToolIndex.validURI(app.resourceURI) != nil else { throw McpAppError.noContent }
        let resource: RuntimeJSON?
        do {
            resource = try await query(ClaudeRuntimeMessage.mcpReadResource(server: app.server, uri: app.resourceURI), on: process, timeout: Self.resourceTimeout)
        } catch AgentRuntimeError.protocolError(let message) {
            throw McpAppError.failed(message)
        }
        let call = mapper.appCalls[app.callID]
        let result = call?.content.map { McpAppBridge.toolResult(content: $0, structured: call?.structured, isError: call?.isError == true) }
        let document = try McpAppDocument.make(resource: resource, input: call?.input, result: result)
        if call != nil, result == nil {
            let notice = String(localized: "The tool result is too large to hand to the view.")
            return McpAppDocument(html: document.html, policy: document.policy, input: document.input, result: nil, notices: document.notices + [notice])
        }
        guard call == nil else { return document }
        let notice = String(localized: "The data of this tool call is no longer available: the view opens without it.")
        return McpAppDocument(html: document.html, policy: document.policy, input: document.input, result: nil, notices: document.notices + [notice])
    }

    func callAppTool(_ app: McpAppReference, tool: String, arguments: RuntimeJSON) async throws -> RuntimeJSON {
        let process = try runningProcess()
        let name = McpAppToolIndex.qualifiedName(server: app.server, tool: tool)
        guard let index = await toolIndex(on: process, containing: name) else {
            throw McpAppError.failed(String(localized: "Claude Code did not give Heka its tool list. Try again in a moment."))
        }
        guard index.tool(server: app.server, name: tool).map({ $0.server == app.server && $0.isCallableByApp }) == true else {
            throw McpAppError.toolRefused(tool)
        }
        let display = "\(tool) (\(app.server))"
        switch await approveViewCall(display: display, arguments: arguments) {
        case .decision(.allowOnce): break
        case .decision(.deny): throw McpAppError.failed(String(localized: "The user did not allow this tool call."))
        default: throw McpAppError.failed(String(localized: "The approval was withdrawn before you answered."))
        }
        let grant = mapper.beginExternalCall(tool: name, arguments: arguments)
        defer { mapper.endExternalCall(grant) }
        let response: RuntimeJSON?
        do {
            response = try await query(ClaudeRuntimeMessage.mcpCall(tool: name, arguments: arguments), on: process, timeout: Self.callTimeout)
        } catch AgentRuntimeError.protocolError(let message) {
            throw McpAppError.failed(message)
        }
        let result = McpAppBridge.toolResult(content: response?["content"], structured: response?["structuredContent"],
                                             isError: response?["isError"]?.bool == true)
        guard let size = try? result.data().count, size > McpAppDocument.maximumResultBytes else { return result }
        let notice = String(localized: "The tool result is too large to hand to the view.")
        return McpAppBridge.toolResult(content: [["type": "text", "text": .string(notice)]], structured: nil, isError: result["isError"]?.bool == true)
    }

    private func approveViewCall(display: String, arguments: RuntimeJSON) async -> AgentApprovalResponse {
        let id = "view-" + UUID().uuidString
        let text = arguments.compactText
        let shown = text.count > Self.maximumApprovalDetail ? String(text.prefix(Self.maximumApprovalDetail)) + "…" : text
        let detail = [String(localized: "An interactive view asked to run this tool."), shown]
            .filter { !$0.isEmpty }.joined(separator: "\n")
        let approval = AgentApproval(id: id, kind: .permission, title: String(localized: "Allow \(display)?"), detail: detail,
                                     decisions: [.allowOnce, .deny])
        let response = await withTaskCancellationHandler {
            await withCheckedContinuation { (waiter: CheckedContinuation<AgentApprovalResponse, Never>) in
                viewApprovals[id] = waiter
                emit([.approvalRequested(approval)])
                if Task.isCancelled { cancelViewApproval(id) }
            }
        } onCancel: {
            Task { await self.cancelViewApproval(id) }
        }
        return response
    }

    private func cancelViewApproval(_ id: String) {
        guard let waiter = viewApprovals.removeValue(forKey: id) else { return }
        waiter.resume(returning: .decision(.cancel))
        emit([.approvalResolved(id: id)])
    }

    private func annotate(_ tool: AgentRuntimeTool) {
        guard let process, !exited else { return emit([.tool(tool)]) }
        unannotatedTools[tool.id] = tool
        Task { [weak self] in await self?.finishAnnotating(tool.id, on: process) }
    }

    private func finishAnnotating(_ id: String, on process: RuntimeProcess) async {
        guard let name = unannotatedTools[id]?.name else { return }
        let watchdog = Task { [weak self] in
            try await Task.sleep(for: Self.annotationTimeout)
            await self?.emitUnannotated(id)
        }
        let index = await toolIndex(on: process, containing: name)
        watchdog.cancel()
        guard var tool = unannotatedTools.removeValue(forKey: id) else { return }
        tool.app = index?.reference(forToolNamed: name, callID: id)
        emit([.tool(tool)])
    }

    private func emitUnannotated(_ id: String) {
        guard let tool = unannotatedTools.removeValue(forKey: id) else { return }
        emit([.tool(tool)])
    }

    private func flushUnannotatedTools() {
        let tools = unannotatedTools.values.sorted { $0.id < $1.id }
        unannotatedTools = [:]
        emit(tools.map { .tool($0) })
    }

    private func toolIndex(on process: RuntimeProcess, containing name: String) async -> McpAppToolIndex? {
        if ContinuousClock.now - absentCheckedAt > Self.absentLifetime { absentTools = [] }
        if let appIndex, appIndex.tools[name] != nil || absentTools.contains(name) { return appIndex }
        if let appIndexFetch { return await appIndexFetch.value }
        if let retryAfter = appIndexRetryAfter, ContinuousClock.now < retryAfter { return appIndex }
        let fetch = Task { [weak self] () -> McpAppToolIndex? in
            guard let status = try? await self?.query(ClaudeRuntimeMessage.mcpStatus, on: process, timeout: Self.indexTimeout) else { return nil }
            return McpAppToolIndex(status: status)
        }
        appIndexFetch = fetch
        let index = await fetch.value
        appIndexFetch = nil
        guard let index else {
            appIndexRetryAfter = .now + Self.indexRetryDelay
            return appIndex
        }
        appIndex = index
        appIndexRetryAfter = nil
        if absentTools.count >= Self.maximumAbsentTools { absentTools = [] }
        absentTools.subtract(index.tools.keys)
        if index.tools[name] == nil { absentTools.insert(name) }
        absentCheckedAt = .now
        return index
    }

    private func emit(_ events: [AgentRuntimeEvent]) {
        if held != nil { held?.append(contentsOf: events) } else { events.forEach { continuation.yield($0) } }
        if events.contains(where: { if case .turnEnded = $0 { true } else { false } }) { viewApprovals.keys.forEach(cancelViewApproval) }
    }

    private func release() {
        let waiting = held ?? []
        held = nil
        waiting.forEach { continuation.yield($0) }
    }

    private func ensureNotStopped() throws {
        if stopped { throw AgentRuntimeError.exited(nil) }
    }

    private func runningProcess() throws -> RuntimeProcess {
        guard let process, held == nil else { throw AgentRuntimeError.notStarted }
        guard !exited else { throw AgentRuntimeError.exited(process.termination?.diagnostic) }
        return process
    }

    private func requestID() -> String {
        nextRequest += 1
        return "req_\(nextRequest)"
    }

    private func write(_ message: RuntimeJSON, to process: RuntimeProcess) throws {
        try process.write(RuntimeFraming.lines.encode(try message.data()))
    }
}

enum ClaudeRuntimeMessage {
    static func initialize(requestID: String) -> RuntimeJSON {
        ["type": "control_request", "request_id": .string(requestID), "request": ["subtype": "initialize", "hooks": nil]]
    }

    static func user(_ text: String) -> RuntimeJSON {
        ["type": "user", "session_id": "", "parent_tool_use_id": nil, "message": ["role": "user", "content": .string(text)]]
    }

    static func setModel(_ model: String, requestID: String) -> RuntimeJSON {
        ["type": "control_request", "request_id": .string(requestID), "request": ["subtype": "set_model", "model": .string(model)]]
    }

    static func setPermissionMode(_ mode: String, requestID: String) -> RuntimeJSON {
        ["type": "control_request", "request_id": .string(requestID), "request": ["subtype": "set_permission_mode", "mode": .string(mode)]]
    }

    static func setEffort(_ effort: String, requestID: String) -> RuntimeJSON {
        ["type": "control_request", "request_id": .string(requestID),
         "request": ["subtype": "apply_flag_settings", "settings": ["effortLevel": .string(effort)]]]
    }

    static func getSettings(requestID: String) -> RuntimeJSON {
        ["type": "control_request", "request_id": .string(requestID), "request": ["subtype": "get_settings"]]
    }

    static func interrupt(requestID: String) -> RuntimeJSON {
        ["type": "control_request", "request_id": .string(requestID), "request": ["subtype": "interrupt"]]
    }

    static func unsupported(requestID: String, subtype: String) -> RuntimeJSON {
        ["type": "control_response",
         "response": ["subtype": "error", "request_id": .string(requestID), "error": .string("Heka does not support \(subtype) requests.")]]
    }
}

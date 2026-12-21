import Foundation
import Observation

@MainActor @Observable final class AgentRuntimeSession {
    let agent: ConversationAgent
    let directory: String
    let createdAt = Date.now
    private(set) var transcript = AgentRuntimeTranscript()
    private(set) var isStarted = false
    private(set) var isStopped = false
    private(set) var skipsPermissions = false
    private(set) var model: String?
    private(set) var effort: String?
    private(set) var mode: String?
    @ObservationIgnored let runtime: any AgentRuntime
    @ObservationIgnored var changed: @MainActor (AgentRuntimeSession) -> Void = { _ in }
    @ObservationIgnored private var consumer: Task<Void, Never>?
    @ObservationIgnored private var answering: Set<String> = []
    @ObservationIgnored private(set) var lastEvent = Date.now
    @ObservationIgnored private(set) var draft = ""

    init(agent: ConversationAgent, runtime: any AgentRuntime, directory: String) {
        self.agent = agent
        self.runtime = runtime
        self.directory = directory
        let events = runtime.events
        consumer = Task { [weak self] in
            for await event in events {
                guard let self else { return }
                apply(event)
            }
        }
    }

    var source: SessionChatSource { SessionChatSource(agent: agent) ?? runtime.provider }
    var capabilities: AgentRuntimeCapabilities { runtime.capabilities }
    var turn: AgentTurn { transcript.turn }
    var status: AgentStatus { transcript.turn.status }
    var sessionID: String? { transcript.sessionID }
    var isLive: Bool { isStarted && !isStopped && !transcript.hasExited }
    var conversationID: String? { sessionID.map { agent.rawValue + ":" + $0 } }
    var hasLostAttachedTerminal: Bool { capabilities.contains(.liveAttach) && transcript.hasExited && !isStopped }

    var accountDirectory: String? { runtime.accountDirectory }

    var resume: AgentResume? {
        guard let sessionID, AgentConversation.isValidSessionID(sessionID) else { return nil }
        return AgentResume(agent: agent, sessionID: sessionID, skipsPermissions: skipsPermissions, isNative: true, model: model, effort: effort,
                           mode: transcript.nativeOptions?.mode ?? mode, directory: directory, accountDirectory: runtime.accountDirectory)
    }

    func start(resuming sessionID: String? = nil, prompt: String? = nil, skippingPermissions: Bool = false,
               model: String? = nil, effort: String? = nil, mode: String? = nil) async throws {
        guard !isStopped else { throw AgentRuntimeError.exited(nil) }
        skipsPermissions = skippingPermissions
        self.model = model
        self.effort = effort
        self.mode = mode
        if prompt != nil { update { $0.expectTurn() } }
        do {
            let request = AgentRuntimeStart(directory: directory, resume: sessionID, model: model, effort: effort, mode: mode, skipsPermissions: skippingPermissions)
            let id = try await runtime.start(request)
            guard !isStopped else {
                await runtime.stop()
                throw AgentRuntimeError.exited(nil)
            }
            isStarted = true
            if transcript.sessionID != id { apply(.sessionStarted(id: id)) }
        } catch {
            if isStopped { update { $0.cancelExpectedTurn() } } else { apply(.exited(error: error.localizedDescription)) }
            throw error
        }
        guard let prompt else { return }
        update { $0.cancelExpectedTurn() }
        try await send(prompt)
    }

    func send(_ text: String) async throws {
        try requireLive()
        if let invocation = RuntimeSlashInvocation(text), let panel = try await runtime.openPanel(invocation) {
            update { $0.show(panel) }
            return
        }
        let started = transcript.turnsStarted
        let ended = transcript.turnsEnded
        let idles = transcript.idleReports
        try await runtime.send(text)
        guard transcript.turnsStarted == started, transcript.turnsEnded == ended, transcript.idleReports == idles else { return }
        update { $0.expectTurn() }
    }

    var panel: AgentPanel? { transcript.panel }

    func performPanel(_ request: AgentPanelRequest) async throws {
        try requireLive()
        guard transcript.panel?.id == request.panelID else {
            throw AgentRuntimeError.protocolError(String(localized: "This panel is no longer open."))
        }
        update { $0.failPanel(request.panelID, error: nil) }
        let outcome: AgentPanelOutcome
        do {
            outcome = try await runtime.performPanel(request)
        } catch {
            update { $0.failPanel(request.panelID, error: error.localizedDescription) }
            return
        }
        switch outcome {
        case .panel(let refreshed):
            update { $0.replacePanel(request.panelID, with: refreshed) }
        case .close(let notice):
            update {
                $0.closePanel(request.panelID)
                if let notice { $0.apply(.notice(notice)) }
            }
        case .prompt(let text):
            update { $0.closePanel(request.panelID) }
            try await send(text)
        }
    }

    func closePanel(_ id: String) {
        update { $0.closePanel(id) }
    }

    func type(_ text: String, submitting: Bool) async throws {
        try requireLive()
        guard submitting else {
            draft += text
            return
        }
        try await submitDraft(adding: text)
    }

    func press(_ keys: [TerminalKey]) async throws {
        for key in keys {
            switch key {
            case .enter: try await submitDraft(adding: "")
            case .escape, .control(3): try await interrupt()
            case .backspace: if !draft.isEmpty { draft.removeLast() }
            case .space: try await type(" ", submitting: false)
            case .tab: try await type("\t", submitting: false)
            default: throw AgentRuntimeError.protocolError(String(localized: "This terminal runs a native agent session: only the enter, escape, ctrl-c, backspace, space and tab keys apply to it."))
            }
        }
    }

    func isSettled(quietFor idle: TimeInterval, since start: Date, now: Date = .now) -> Bool {
        transcript.wait != .running && now.timeIntervalSince(max(lastEvent, start)) >= idle
    }

    func interrupt() async throws {
        try requireLive()
        if transcript.isAwaitingTurnStart { update { $0.cancelExpectedTurn() } }
        try await runtime.interrupt()
    }

    func setOptions(model: String?, effort: String?) async throws {
        try requireLive()
        guard model != nil || effort != nil else { return }
        if let model, let options = transcript.nativeOptions, !options.choices.contains(where: { $0.id == model }) {
            throw AgentRuntimeError.unknownModel(model)
        }
        try await runtime.setOptions(model: model, effort: effort)
        if let model { self.model = model }
        if let effort { self.effort = effort }
        changed(self)
    }

    func setMode(_ id: String) async throws {
        try requireLive()
        if let options = transcript.nativeOptions, !options.modes.isEmpty, !options.modes.contains(where: { $0.id == id }) {
            throw AgentRuntimeError.unknownMode(id)
        }
        try await runtime.setMode(id)
        mode = id
        changed(self)
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        guard let approval = transcript.turn.approval(approvalID), !answering.contains(approvalID) else {
            throw AgentRuntimeError.unknownApproval
        }
        try Self.validate(response, for: approval)
        answering.insert(approvalID)
        defer { answering.remove(approvalID) }
        do {
            try await runtime.respond(to: approvalID, with: response)
        } catch AgentRuntimeError.unknownApproval {
            apply(.approvalResolved(id: approvalID))
            throw AgentRuntimeError.unknownApproval
        }
        apply(.approvalResolved(id: approvalID))
    }

    func terminal() async -> AgentRuntimeTerminal? {
        guard capabilities.contains(.liveAttach), isLive else { return nil }
        return await runtime.terminal()
    }

    func stop() async {
        guard !isStopped else { return }
        isStopped = true
        await runtime.stop()
        consumer?.cancel()
        consumer = nil
        changed(self)
    }

    private func submitDraft(adding text: String) async throws {
        let message = draft + text
        guard !message.isEmpty else { return }
        try requireLive()
        draft = ""
        do { try await send(message) } catch {
            draft = message + draft
            throw error
        }
    }

    private func requireLive() throws {
        guard isStarted else { throw AgentRuntimeError.notStarted }
        guard !isStopped, !transcript.hasExited else { throw AgentRuntimeError.exited(transcript.exitError) }
    }

    private func apply(_ event: AgentRuntimeEvent) {
        lastEvent = .now
        update { $0.apply(event) }
    }

    private func update(_ change: (inout AgentRuntimeTranscript) -> Void) {
        change(&transcript)
        changed(self)
    }

    private static func validate(_ response: AgentApprovalResponse, for approval: AgentApproval) throws {
        guard approval.accepts(response) else { throw AgentRuntimeError.protocolError(String(localized: "This answer isn’t offered for this request.")) }
    }
}

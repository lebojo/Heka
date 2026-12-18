import Foundation

enum AgentRuntimeWait: Equatable, Sendable {
    case running
    case awaitingApproval(AgentApproval)
    case finished(AgentTurnOutcome?, error: String?)
}

struct AgentRuntimeTranscript: Sendable {
    private(set) var sessionID: String?
    private(set) var approvals: [AgentApproval] = []
    private(set) var isTurnRunning = false
    private(set) var expectsTurn = false
    private(set) var turnsStarted = 0
    private(set) var turnsEnded = 0
    private(set) var idleReports = 0
    private(set) var lastOutcome: AgentTurnOutcome?
    private(set) var lastError: String?
    private(set) var options = AgentOptionsReport()
    private(set) var nativeOptions: NativeAgentOptions?
    private(set) var hasExited = false
    private(set) var exitError: String?
    private(set) var panel: AgentPanel?
    private var log = ChatMessageLog()

    var messages: [SessionMessage] { log.messages }

    var turn: AgentTurn {
        AgentTurn(state: state, approvals: approvals, outcome: lastOutcome, error: lastError, hasExited: hasExited, options: nativeOptions,
                  panel: panel)
    }

    var state: AgentTurn.State {
        if !approvals.isEmpty { return .awaitingApproval }
        return isTurnRunning || expectsTurn ? .running : .idle
    }

    var wait: AgentRuntimeWait {
        if let approval = approvals.first { return .awaitingApproval(approval) }
        if state == .running { return .running }
        return .finished(lastOutcome, error: lastError)
    }

    func isPending(_ approvalID: String) -> Bool {
        approvals.contains { $0.id == approvalID }
    }

    mutating func expectTurn() {
        guard !hasExited, !isTurnRunning else { return }
        expectsTurn = true
    }

    var isAwaitingTurnStart: Bool { expectsTurn && !isTurnRunning && approvals.isEmpty }

    mutating func cancelExpectedTurn() {
        expectsTurn = false
    }

    mutating func show(_ panel: AgentPanel) {
        guard !hasExited else { return }
        self.panel = panel
    }

    mutating func replacePanel(_ id: String, with refreshed: AgentPanel) {
        guard panel?.id == id else { return }
        panel = refreshed
    }

    mutating func failPanel(_ id: String, error: String?) {
        guard panel?.id == id else { return }
        panel?.error = error
    }

    mutating func closePanel(_ id: String? = nil) {
        guard let panel, id == nil || panel.id == id else { return }
        self.panel = nil
    }

    mutating func apply(_ event: AgentRuntimeEvent) {
        switch event {
        case .sessionStarted(let id):
            sessionID = id
        case .history(let events):
            events.forEach { apply($0) }
        case .turnStarted:
            isTurnRunning = true
            expectsTurn = false
            turnsStarted += 1
            lastOutcome = nil
            lastError = nil
        case .userMessage(let id, let text):
            log.addText(text, id: "user:\(id)", kind: .input)
        case .assistantText(let id, let text):
            log.addText(text, id: "assistant:\(id)", kind: .assistant)
        case .reasoning(let id, let text):
            log.addText(text, id: "reasoning:\(id)", kind: .reasoning)
        case .tool(let tool):
            log.upsert(Self.message(for: tool))
        case .approvalRequested(let approval):
            if let index = approvals.firstIndex(where: { $0.id == approval.id }) {
                approvals[index] = approval
            } else {
                approvals.append(approval)
            }
        case .approvalResolved(let id):
            approvals.removeAll { $0.id == id }
        case .options(let report):
            options = report
        case .nativeOptions(let reported):
            nativeOptions = reported
        case .notice(let text):
            log.addText(text, id: "notice:\(UUID().uuidString)", kind: .notice)
        case .commandResult(let command, let text):
            log.upsert(SessionMessage(id: "command:\(UUID().uuidString)", kind: .commandResult, text: text, title: "/\(command)"))
            show(AgentPanel(resultOf: command, text: text))
        case .turnEnded(_, let outcome, let error):
            endTurn(outcome, error: error)
        case .idle:
            settle()
        case .exited(let error):
            if isTurnRunning || expectsTurn { endTurn(.failed, error: error ?? String(localized: "The agent stopped.")) }
            hasExited = true
            exitError = error
            approvals = []
            panel = nil
            if let error { log.addText(error, id: "notice:exit", kind: .notice) }
        }
        log.trim()
    }

    private mutating func settle() {
        if isTurnRunning { turnsEnded += 1 }
        idleReports += 1
        isTurnRunning = false
        expectsTurn = false
        approvals = []
    }

    private mutating func endTurn(_ outcome: AgentTurnOutcome, error: String?) {
        isTurnRunning = false
        expectsTurn = false
        turnsEnded += 1
        lastOutcome = outcome
        lastError = error
        approvals = []
        switch outcome {
        case .failed:
            log.addText(error ?? String(localized: "The agent couldn’t finish its turn."), id: "notice:turn:\(turnsEnded)", kind: .notice)
        case .interrupted:
            log.addText(String(localized: "Turn interrupted."), id: "notice:turn:\(turnsEnded)", kind: .notice)
        case .completed:
            break
        }
    }

    private static func message(for tool: AgentRuntimeTool) -> SessionMessage {
        let output = tool.output.flatMap { ChatMessageLog.visibleText($0).isEmpty ? nil : $0 }
        let text = output ?? tool.detail ?? tool.summary
        return SessionMessage(id: "tool:\(tool.id)", kind: .tool, text: ChatMessageLog.bounded(text), title: tool.name,
                              toolState: tool.state, detail: ChatMessageLog.bounded(tool.summary), app: tool.app)
    }
}

import Foundation

struct CopilotRuntimeMapper: Sendable {
    static let outputLimit = 262_144

    private(set) var isInTurn = false
    private(set) var model = CopilotModelState()
    private var turnID: String?
    private var turnAborted = false
    private var turnError: String?
    private var texts: [String: String] = [:]
    private var reasoning: [String: String] = [:]
    private var tools: [String: AgentRuntimeTool] = [:]
    private var summaries: Set<String> = []
    private var turnReplies: Set<String> = []

    mutating func map(_ event: RuntimeJSON, replaying: Bool = false) -> [AgentRuntimeEvent] {
        guard let type = event["type"]?.string else { return [] }
        let data = event["data"] ?? .object([:])
        let eventID = event["id"]?.string ?? UUID().uuidString
        switch type {
        case "session.start":
            return selectModel(data["selectedModel"]?.string)
        case "session.resume":
            let notice: [AgentRuntimeEvent] = !replaying && data["alreadyInUse"]?.bool == true
                ? [.notice(String(localized: "This Copilot session is also open in another Copilot process."))] : []
            return notice + selectModel(data["selectedModel"]?.string)
        case "session.model_change":
            return changeModel(data)
        case "session.auto_mode_resolved":
            return runModel(data["chosenModel"]?.string)
        case "user.message":
            return userMessage(data, eventID: eventID, replaying: replaying)
        case "assistant.turn_start":
            return replaying ? [] : startTurn(id: data["interactionId"]?.string ?? data["turnId"]?.string)
        case "assistant.message_delta":
            return appendText(data)
        case "assistant.message":
            return finishText(data)
        case "assistant.reasoning_delta":
            return appendReasoning(data)
        case "assistant.reasoning":
            return finishReasoning(data)
        case "tool.execution_start":
            return startTool(data)
        case "tool.shell_output":
            return appendToolOutput(data)
        case "tool.execution_complete":
            return finishTool(data)
        case "permission.requested":
            guard !replaying, data["resolvedByHook"]?.bool != true,
                  let approval = CopilotRuntimeApprovals.permission(from: data) else { return [] }
            return [.approvalRequested(approval)]
        case "permission.completed", "user_input.completed":
            return data["requestId"]?.string.map { [.approvalResolved(id: $0)] } ?? []
        case "user_input.requested":
            guard !replaying, let approval = CopilotRuntimeApprovals.question(from: data) else { return [] }
            return [.approvalRequested(approval)]
        case "abort":
            turnAborted = true
            return []
        case "session.error":
            return sessionError(data, replaying: replaying)
        case "session.warning":
            return replaying ? [] : data["message"]?.string.map { [.notice($0)] } ?? []
        case "session.idle":
            return replaying ? [] : endTurn(aborted: data["aborted"]?.bool == true)
        default:
            return []
        }
    }

    mutating func connectionClosed(_ error: String?) -> [AgentRuntimeEvent] {
        guard isInTurn else { return [] }
        turnError = error ?? turnError
        return endTurn(aborted: false, forcedFailure: true)
    }

    private mutating func selectModel(_ name: String?) -> [AgentRuntimeEvent] {
        guard let reported = CopilotModel(reported: name) else { return [] }
        return report(CopilotModelState(choosing: reported))
    }

    private mutating func runModel(_ name: String?) -> [AgentRuntimeEvent] {
        guard let reported = CopilotModel(reported: name) else { return [] }
        return report(CopilotModelState(selected: model.selected, running: reported))
    }

    private mutating func changeModel(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let reported = CopilotModel(reported: data["newModel"]?.string) else { return [] }
        let isAutomatic = data["source"]?.string == "automatic"
        if isAutomatic, model.selected?.isAutomatic == true { return runModel(reported.id) }
        if isAutomatic, model.selected == nil, data["cause"]?.string != "initial_resolution" { return runModel(reported.id) }
        return report(CopilotModelState(choosing: reported))
    }

    private mutating func report(_ state: CopilotModelState) -> [AgentRuntimeEvent] {
        guard state != model else { return [] }
        model = state
        return [.options(AgentOptionsReport(copilot: state))]
    }

    private mutating func userMessage(_ data: RuntimeJSON, eventID: String, replaying: Bool) -> [AgentRuntimeEvent] {
        let text = data["content"]?.string ?? ""
        var events = replaying || isInTurn ? [] : startTurn(id: data["interactionId"]?.string)
        turnReplies = []
        guard !text.isEmpty else { return events }
        events.append(.userMessage(id: data["messageId"]?.string ?? eventID, text: text))
        return events
    }

    private mutating func startTurn(id: String?) -> [AgentRuntimeEvent] {
        guard !isInTurn else { return [] }
        isInTurn = true
        turnID = id
        turnAborted = false
        turnError = nil
        return [.turnStarted(id: id)]
    }

    private mutating func endTurn(aborted: Bool, forcedFailure: Bool = false) -> [AgentRuntimeEvent] {
        guard isInTurn else { return [] }
        let outcome: AgentTurnOutcome = if aborted || turnAborted { .interrupted }
            else if forcedFailure || turnError != nil { .failed }
            else { .completed }
        let event = AgentRuntimeEvent.turnEnded(id: turnID, outcome: outcome, error: outcome == .failed ? turnError : nil)
        isInTurn = false
        turnID = nil
        turnAborted = false
        turnError = nil
        let finished = finishRunningTools(failed: outcome != .completed)
        tools = [:]
        summaries = []
        texts = [:]
        reasoning = [:]
        return finished + [event]
    }

    private mutating func finishRunningTools(failed: Bool) -> [AgentRuntimeEvent] {
        tools.values.filter { $0.state == .running }.sorted { $0.id < $1.id }.map { tool in
            var tool = tool
            tool.state = failed ? .failed : .completed
            tools[tool.id] = tool
            return .tool(tool)
        }
    }

    private mutating func sessionError(_ data: RuntimeJSON, replaying: Bool) -> [AgentRuntimeEvent] {
        let message = data["message"]?.string ?? String(localized: "GitHub Copilot reported an error.")
        guard !replaying else { return [] }
        guard isInTurn else { return [.notice(message)] }
        turnError = message
        return []
    }

    private mutating func appendText(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = data["messageId"]?.string, let delta = data["deltaContent"]?.string, !delta.isEmpty else { return [] }
        let text = texts[id, default: ""] + delta
        texts[id] = text
        return [.assistantText(id: id, text: text)]
    }

    private mutating func finishText(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = data["messageId"]?.string else { return [] }
        let content = data["content"]?.string ?? ""
        var events: [AgentRuntimeEvent] = []
        if !content.isEmpty {
            turnReplies.insert(content.trimmingCharacters(in: .whitespacesAndNewlines))
            if texts[id] != content {
                texts[id] = content
                events.append(.assistantText(id: id, text: content))
            }
        }
        return events
    }

    private mutating func appendReasoning(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = data["reasoningId"]?.string, let delta = data["deltaContent"]?.string, !delta.isEmpty else { return [] }
        let text = reasoning[id, default: ""] + delta
        reasoning[id] = text
        return [.reasoning(id: id, text: text)]
    }

    private mutating func finishReasoning(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = data["reasoningId"]?.string, let content = data["content"]?.string, !content.isEmpty,
              reasoning[id] != content else { return [] }
        reasoning[id] = content
        return [.reasoning(id: id, text: content)]
    }

    private mutating func startTool(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = data["toolCallId"]?.string else { return [] }
        let name = data["toolName"]?.string ?? String(localized: "Tool")
        let arguments = data["arguments"] ?? .null
        if name == "task_complete" {
            summaries.insert(id)
            return taskSummary(arguments["summary"]?.string, call: id)
        }
        let tool = AgentRuntimeTool(id: id, name: name,
                                    summary: Self.summary(of: arguments, shell: data["shellToolInfo"]),
                                    detail: Self.detail(of: arguments),
                                    output: nil, state: .running)
        tools[id] = tool
        return [.tool(tool)]
    }

    private func taskSummary(_ text: String?, call: String) -> [AgentRuntimeEvent] {
        guard let text, !text.isEmpty,
              !turnReplies.contains(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return [] }
        return [.assistantText(id: "tool:\(call)", text: text)]
    }

    private mutating func appendToolOutput(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = data["toolCallId"]?.string, var tool = tools[id], let text = data["text"]?.string, !text.isEmpty else { return [] }
        tool.output = Self.capped((tool.output ?? "") + text)
        tools[id] = tool
        return [.tool(tool)]
    }

    private mutating func finishTool(_ data: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = data["toolCallId"]?.string, !summaries.contains(id) else { return [] }
        var tool = tools[id] ?? AgentRuntimeTool(id: id, name: String(localized: "Tool"), summary: "", detail: nil, output: nil, state: .running)
        let result = data["result"]
        let output = (result?["detailedContent"]?.string ?? result?["content"]?.string)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let error = data["error"]?["message"]?.string
        let succeeded = data["success"]?.bool ?? (error == nil)
        tool.state = succeeded ? .completed : .failed
        tool.output = [output, succeeded ? nil : error].compactMap { $0 }.first { !$0.isEmpty }.map(Self.capped) ?? tool.output
        tools[id] = nil
        return [.tool(tool)]
    }

    static func summary(of arguments: RuntimeJSON, shell: RuntimeJSON?) -> String {
        if let command = shell?["displayCommand"]?.string, !command.isEmpty { return command }
        let keys = ["command", "path", "file_path", "pattern", "url", "query", "intent", "description", "prompt"]
        if let value = keys.lazy.compactMap({ arguments[$0]?.string }).first(where: { !$0.isEmpty }) { return value }
        if let parts = arguments["command"]?.array?.compactMap(\.string), !parts.isEmpty { return parts.joined(separator: " ") }
        guard let object = arguments.object else { return arguments.string ?? "" }
        return object.keys.sorted().lazy.compactMap { object[$0]?.string }.first { !$0.isEmpty } ?? ""
    }

    static func detail(of arguments: RuntimeJSON) -> String? {
        guard arguments["command"] != nil else { return nil }
        return arguments["description"]?.string
    }

    static func capped(_ text: String) -> String {
        guard text.utf8.count > outputLimit else { return text }
        return String(decoding: Data(text.utf8).suffix(outputLimit), as: UTF8.self)
    }
}

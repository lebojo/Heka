import Foundation

enum ClaudeRuntimeOutput: Equatable, Sendable {
    case event(AgentRuntimeEvent)
    case controlResponse(requestID: String, error: String?, response: RuntimeJSON?)
    case unsupportedRequest(requestID: String, subtype: String)
    case backgroundTasks([RuntimeJSON])
    case commandsChanged(RuntimeJSON)
    case permissionMode(String)
    case reply(RuntimeJSON)
}

struct McpAppCallRecord: Equatable, Sendable {
    var input: RuntimeJSON?
    var content: RuntimeJSON?
    var structured: RuntimeJSON?
    var isError = false
}

struct ClaudeRuntimeMapper: Sendable {
    static let maximumAppCalls = 8
    static let maximumRecordedBytes = 1_048_576
    static let mcpToolPrefix = "mcp__"

    private enum BlockKind: Sendable {
        case text, thinking
    }

    private(set) var sessionID: String?
    private(set) var isTurnRunning = false
    private(set) var pendingApprovals: [String: ClaudeRuntimeApproval] = [:]
    private var interruptRequested = false
    private var reportedModel: String?
    private var tools: [String: AgentRuntimeTool] = [:]
    private var recordsPerMessage: [String: Int] = [:]
    private var streamedText: [String: String] = [:]
    private var streamedKinds: [String: BlockKind] = [:]
    private var streamMessage: String?
    private var appCallOrder: [String] = []
    private(set) var appCalls: [String: McpAppCallRecord] = [:]
    private(set) var externalCalls = 0
    private var approvedCalls: [UUID: ApprovedCall] = [:]

    struct ApprovedCall: Equatable, Sendable {
        let tool: String
        let input: RuntimeJSON
        let expires: Date
    }

    static let approvalLifetime: TimeInterval = 30

    mutating func adopt(sessionID: String) {
        self.sessionID = sessionID
    }

    mutating func beginTurn() -> [AgentRuntimeEvent] {
        guard !isTurnRunning else { return [] }
        isTurnRunning = true
        interruptRequested = false
        return [.turnStarted(id: nil)]
    }

    mutating func beginExternalCall(tool: String, arguments: RuntimeJSON, now: Date = Date()) -> UUID {
        externalCalls += 1
        let token = UUID()
        approvedCalls[token] = ApprovedCall(tool: tool, input: arguments, expires: now.addingTimeInterval(Self.approvalLifetime))
        return token
    }

    mutating func endExternalCall(_ token: UUID) {
        externalCalls = max(0, externalCalls - 1)
        approvedCalls[token] = nil
    }

    private mutating func consumeApproval(tool: String, input: RuntimeJSON, now: Date) -> Bool {
        approvedCalls = approvedCalls.filter { $0.value.expires > now }
        guard let match = approvedCalls.first(where: { $0.value.tool == tool && $0.value.input == input }) else { return false }
        approvedCalls[match.key] = nil
        return true
    }

    mutating func requestInterrupt() {
        if isTurnRunning { interruptRequested = true }
    }

    mutating func consume(_ line: RuntimeJSON, now: Date = Date()) -> [ClaudeRuntimeOutput] {
        switch line["type"]?.string {
        case "control_response": controlResponse(line["response"])
        case "control_request": controlRequest(line, now: now)
        case "control_cancel_request": cancel(line["request_id"]?.string).map(ClaudeRuntimeOutput.event)
        case "system" where line["subtype"]?.string == "background_tasks_changed": [.backgroundTasks(line["tasks"]?.array ?? [])]
        case "system" where line["subtype"]?.string == "commands_changed": [.commandsChanged(line)]
        case "system": system(line).map(ClaudeRuntimeOutput.event) + Self.permissionMode(in: line)
        case "stream_event" where Self.isMainThread(line): live(stream(line["event"], message: line["api_message_id"]?.string))
        case "assistant" where Self.isMainThread(line): live(assistant(line["message"]))
        case "user" where Self.isMainThread(line): live(toolResults(in: line["message"]?["content"], structured: line["tool_use_result"]))
        case "result": result(line).map(ClaudeRuntimeOutput.event)
        default: []
        }
    }

    mutating func replay(_ record: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard record["isSidechain"]?.bool != true, let message = record["message"] else { return [] }
        switch record["type"]?.string {
        case "assistant": return assistant(message)
        case "user": return replayUser(record, message: message)
        default: return []
        }
    }

    mutating func finishReplay() -> [AgentRuntimeEvent] {
        let unfinished = tools.values.sorted { $0.id < $1.id }
        tools = [:]
        recordsPerMessage = [:]
        return unfinished.map { tool in
            var tool = tool
            tool.state = .failed
            return .tool(tool)
        }
    }

    mutating func respond(to approvalID: String, with response: AgentApprovalResponse) throws -> RuntimeJSON {
        guard let approval = pendingApprovals.removeValue(forKey: approvalID) else { throw AgentRuntimeError.unknownApproval }
        return approval.reply(response)
    }

    mutating func processEnded(stopping: Bool, error: String?) -> [AgentRuntimeEvent] {
        var events = resolveAllApprovals()
        if isTurnRunning {
            events += endTurn(outcome: stopping || interruptRequested ? .interrupted : .failed,
                              error: stopping ? nil : error ?? String(localized: "Claude Code stopped during the turn."))
        }
        return events
    }

    private mutating func live(_ events: [AgentRuntimeEvent]) -> [ClaudeRuntimeOutput] {
        guard !events.isEmpty else { return [] }
        return (beginTurn() + events).map(ClaudeRuntimeOutput.event)
    }

    private mutating func controlResponse(_ response: RuntimeJSON?) -> [ClaudeRuntimeOutput] {
        guard let response, let requestID = response["request_id"]?.string else { return [] }
        let error = response["subtype"]?.string == "error" ? response["error"]?.compactText ?? String(localized: "Claude Code refused the request.") : nil
        return [.controlResponse(requestID: requestID, error: error, response: response["response"])]
    }

    private mutating func controlRequest(_ line: RuntimeJSON, now: Date) -> [ClaudeRuntimeOutput] {
        guard let requestID = line["request_id"]?.string, let request = line["request"] else { return [] }
        let subtype = request["subtype"]?.string ?? ""
        guard subtype == "can_use_tool" else { return [.unsupportedRequest(requestID: requestID, subtype: subtype)] }
        let approval = ClaudeRuntimeApproval(requestID: requestID, request: request)
        if ClaudeRuntimeApproval.isViewCall(request), let tool = request["tool_name"]?.string,
           consumeApproval(tool: tool, input: request["input"] ?? .object([:]), now: now) { return [.reply(approval.reply(.decision(.allowOnce)))] }
        pendingApprovals[requestID] = approval
        let started = externalCalls > 0 && !isTurnRunning ? [] : beginTurn()
        return (started + [.approvalRequested(approval.approval)]).map(ClaudeRuntimeOutput.event)
    }

    private mutating func cancel(_ requestID: String?) -> [AgentRuntimeEvent] {
        guard let requestID, pendingApprovals.removeValue(forKey: requestID) != nil else { return [] }
        return [.approvalResolved(id: requestID)]
    }

    private static func permissionMode(in line: RuntimeJSON) -> [ClaudeRuntimeOutput] {
        guard ["init", "status"].contains(line["subtype"]?.string), let mode = line["permissionMode"]?.string else { return [] }
        return [.permissionMode(ClaudeRuntimeOptions.normalized(mode))]
    }

    private mutating func system(_ line: RuntimeJSON) -> [AgentRuntimeEvent] {
        switch line["subtype"]?.string {
        case "init":
            var events: [AgentRuntimeEvent] = []
            if let id = line["session_id"]?.string, id != sessionID {
                sessionID = id
                events.append(.sessionStarted(id: id))
            }
            guard let model = line["model"]?.string, model != reportedModel else { return events }
            reportedModel = model
            return events + [.options(AgentOptionsReport(model: AgentModel(reported: model)))]
        case "status" where line["status"]?.string == "requesting":
            return beginTurn()
        default:
            return []
        }
    }

    private mutating func stream(_ event: RuntimeJSON?, message: String?) -> [AgentRuntimeEvent] {
        guard let event else { return [] }
        switch event["type"]?.string {
        case "message_start":
            streamMessage = event["message"]?["id"]?.string
            return beginTurn()
        case "content_block_start":
            return startBlock(event["content_block"], key: blockKey(message, event["index"]?.int))
        case "content_block_delta":
            return appendDelta(event["delta"], key: blockKey(message, event["index"]?.int))
        default:
            return []
        }
    }

    private func blockKey(_ message: String?, _ index: Int?) -> String? {
        guard let message = message ?? streamMessage, let index else { return nil }
        return "\(message):\(index)"
    }

    private mutating func startBlock(_ block: RuntimeJSON?, key: String?) -> [AgentRuntimeEvent] {
        guard let block, let key else { return [] }
        switch block["type"]?.string {
        case "text":
            streamedKinds[key] = .text
            streamedText[key] = block["text"]?.string ?? ""
        case "thinking":
            streamedKinds[key] = .thinking
            streamedText[key] = block["thinking"]?.string ?? ""
        case "tool_use":
            guard let id = block["id"]?.string, tools[id] == nil else { return [] }
            return [startTool(id: id, name: block["name"]?.string, input: nil)]
        default:
            break
        }
        return []
    }

    private mutating func appendDelta(_ delta: RuntimeJSON?, key: String?) -> [AgentRuntimeEvent] {
        guard let delta, let key, let kind = streamedKinds[key] else { return [] }
        let piece: String? = switch (kind, delta["type"]?.string) {
        case (.text, "text_delta"): delta["text"]?.string
        case (.thinking, "thinking_delta"): delta["thinking"]?.string
        default: nil
        }
        guard let piece, !piece.isEmpty else { return [] }
        let text = streamedText[key, default: ""] + piece
        streamedText[key] = text
        return [kind == .text ? .assistantText(id: key, text: text) : .reasoning(id: key, text: text)]
    }

    private mutating func assistant(_ message: RuntimeJSON?) -> [AgentRuntimeEvent] {
        guard let message, let blocks = message["content"]?.array else { return [] }
        let messageID = message["id"]?.string ?? UUID().uuidString
        let base = recordsPerMessage[messageID, default: 0]
        recordsPerMessage[messageID] = base + blocks.count
        return blocks.enumerated().flatMap { offset, block in
            finalBlock(block, key: "\(messageID):\(base + offset)")
        }
    }

    private mutating func finalBlock(_ block: RuntimeJSON, key: String) -> [AgentRuntimeEvent] {
        let streamed = streamedText.removeValue(forKey: key)
        streamedKinds[key] = nil
        switch block["type"]?.string {
        case "text":
            let text = block["text"]?.string ?? ""
            return text.isEmpty || text == streamed ? [] : [.assistantText(id: key, text: text)]
        case "thinking":
            let text = block["thinking"]?.string ?? ""
            return text.isEmpty || text == streamed ? [] : [.reasoning(id: key, text: text)]
        case "tool_use":
            guard let id = block["id"]?.string else { return [] }
            return [startTool(id: id, name: block["name"]?.string, input: block["input"])]
        default:
            return []
        }
    }

    private mutating func startTool(id: String, name: String?, input: RuntimeJSON?) -> AgentRuntimeEvent {
        let name = name ?? tools[id]?.name ?? String(localized: "Tool")
        let tool = AgentRuntimeTool(id: id, name: name, summary: input.map(ClaudeRuntimeTool.summary) ?? "",
                                    detail: input.flatMap(ClaudeRuntimeTool.detail), output: nil, state: .running)
        tools[id] = tool
        if name.hasPrefix(Self.mcpToolPrefix), let input { record(id) { $0.input = input } }
        return .tool(tool)
    }

    private mutating func record(_ id: String, _ change: (inout McpAppCallRecord) -> Void) {
        if appCalls[id] == nil {
            appCallOrder.append(id)
            if appCallOrder.count > Self.maximumAppCalls { appCalls[appCallOrder.removeFirst()] = nil }
        }
        change(&appCalls[id, default: McpAppCallRecord()])
    }

    private mutating func toolResults(in content: RuntimeJSON?, structured: RuntimeJSON? = nil) -> [AgentRuntimeEvent] {
        let blocks = content?.array ?? []
        let single = blocks.filter { $0["type"]?.string == "tool_result" }.count == 1
        return blocks.compactMap { block in
            guard block["type"]?.string == "tool_result", let id = block["tool_use_id"]?.string else { return nil }
            var tool = tools.removeValue(forKey: id)
                ?? AgentRuntimeTool(id: id, name: String(localized: "Tool"), summary: "", detail: nil, output: nil, state: .running)
            tool.output = ClaudeRuntimeTool.text(block["content"])
            tool.state = block["is_error"]?.bool == true ? .failed : .completed
            if tool.name.hasPrefix(Self.mcpToolPrefix) {
                let oversized = (tool.output?.utf8.count ?? 0) > Self.maximumRecordedBytes
                let result = single && !oversized ? structured : nil
                record(id) {
                    $0.content = oversized ? nil : result?["content"]?.array != nil ? result?["content"] : Self.textContent(tool.output ?? "")
                    $0.structured = result?["structuredContent"]
                    $0.isError = tool.state == .failed
                }
            }
            return .tool(tool)
        }
    }

    private static func textContent(_ text: String) -> RuntimeJSON {
        [["type": "text", "text": .string(text)]]
    }

    private mutating func replayUser(_ record: RuntimeJSON, message: RuntimeJSON) -> [AgentRuntimeEvent] {
        let id = record["uuid"]?.string ?? UUID().uuidString
        let visible = !Self.isHidden(record)
        if let text = message["content"]?.string {
            return visible && !Self.isMarkup(text) ? [.userMessage(id: id, text: text)] : []
        }
        let blocks = message["content"]?.array ?? []
        let texts: [AgentRuntimeEvent] = blocks.enumerated().compactMap { index, block in
            guard visible, block["type"]?.string == "text", let text = block["text"]?.string, !Self.isMarkup(text) else { return nil }
            return .userMessage(id: "\(id):\(index)", text: text)
        }
        return texts + toolResults(in: message["content"])
    }

    private mutating func result(_ line: RuntimeJSON) -> [AgentRuntimeEvent] {
        let failed = line["is_error"]?.bool == true || line["subtype"]?.string.map { $0 != "success" } == true
        let error = failed ? Self.error(in: line) : nil
        guard isTurnRunning else { return error.map { [.notice($0)] } ?? [] }
        let aborted = line["terminal_reason"]?.string?.hasPrefix("aborted") == true
        let outcome: AgentTurnOutcome = aborted || (failed && interruptRequested) ? .interrupted : failed ? .failed : .completed
        guard (line["queued_turn_count"]?.int ?? 0) == 0 else { return resolveAllApprovals() + continueWithQueuedTurn(outcome: outcome, error: error) }
        return resolveAllApprovals() + endTurn(outcome: outcome, error: outcome == .failed ? error : nil)
    }

    private mutating func continueWithQueuedTurn(outcome: AgentTurnOutcome, error: String?) -> [AgentRuntimeEvent] {
        let ended = endTurn(outcome: outcome, error: nil).dropLast()
        isTurnRunning = true
        let notice: [AgentRuntimeEvent] = outcome == .failed ? error.map { [.notice($0)] } ?? [] : []
        return Array(ended) + notice
    }

    private mutating func endTurn(outcome: AgentTurnOutcome, error: String?) -> [AgentRuntimeEvent] {
        var events: [AgentRuntimeEvent] = []
        if outcome != .completed {
            events = tools.values.sorted { $0.id < $1.id }.map { tool in
                var tool = tool
                tool.state = .failed
                return .tool(tool)
            }
            tools = [:]
        }
        isTurnRunning = false
        interruptRequested = false
        recordsPerMessage = [:]
        streamedText = [:]
        streamedKinds = [:]
        streamMessage = nil
        return events + [.turnEnded(id: nil, outcome: outcome, error: error)]
    }

    private mutating func resolveAllApprovals() -> [AgentRuntimeEvent] {
        let identifiers = pendingApprovals.keys.sorted()
        pendingApprovals = [:]
        return identifiers.map { .approvalResolved(id: $0) }
    }

    private static func error(in line: RuntimeJSON) -> String {
        if let result = line["result"]?.string, !result.isEmpty { return result }
        let errors = (line["errors"]?.array ?? []).compactMap(\.string).filter { !$0.hasPrefix("[ede_diagnostic]") }
        if !errors.isEmpty { return errors.joined(separator: "\n") }
        return String(localized: "Claude Code could not finish the turn (\(line["subtype"]?.string ?? "error")).")
    }

    private static func isMainThread(_ line: RuntimeJSON) -> Bool {
        line["parent_tool_use_id"]?.string == nil
    }

    private static func isHidden(_ record: RuntimeJSON) -> Bool {
        let flags = ["isMeta", "isSynthetic", "isCompactSummary"].contains { record[$0]?.bool == true }
        let origin = record["origin"]?["kind"]?.string
        return flags || origin.map { $0 != "human" } == true
    }

    private static func isMarkup(_ text: String) -> Bool {
        ["<local-command-", "<command-name>", "<system-reminder>", "<task-notification>", "[Request interrupted"].contains { text.hasPrefix($0) }
    }
}

enum ClaudeRuntimeTool {
    static func summary(of input: RuntimeJSON) -> String {
        let keys = ["command", "file_path", "notebook_path", "pattern", "path", "url", "query", "skill", "description", "prompt"]
        if let value = keys.lazy.compactMap({ input[$0]?.string }).first(where: { !$0.isEmpty }) { return value }
        if let questions = input["questions"]?.array {
            return questions.compactMap { $0["question"]?.string }.joined(separator: "\n")
        }
        guard let object = input.object, !object.isEmpty else { return "" }
        return input.compactText
    }

    static func detail(of input: RuntimeJSON) -> String? {
        guard input["command"]?.string != nil else { return nil }
        return input["description"]?.string
    }

    static func text(_ content: RuntimeJSON?) -> String {
        if let text = content?.string { return text }
        return (content?.array ?? []).compactMap { $0["text"]?.string }.joined(separator: "\n")
    }
}

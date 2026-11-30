import Foundation

struct OpenCodeRuntimeMapper: Sendable {
    var sessionID: String?
    private(set) var isInTurn = false
    private(set) var pending: [String: OpenCodeRuntimePending] = [:]
    private var texts: [String: String] = [:]
    private var tools: [String: AgentRuntimeTool] = [:]
    private var inbox: [String: String] = [:]
    private var answers: [String: [String: RuntimeJSON]] = [:]

    init(sessionID: String? = nil) {
        self.sessionID = sessionID
    }

    static func eventSessionID(_ event: RuntimeJSON) -> String? {
        guard let data = event["data"] else { return nil }
        return data["sessionID"]?.string ?? data["form"]?["sessionID"]?.string
    }

    mutating func map(_ event: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let sessionID, let type = event["type"]?.string, let data = event["data"],
              Self.eventSessionID(event) == sessionID else { return [] }
        switch type {
        case "session.execution.started":
            guard !isInTurn else { return [] }
            isInTurn = true
            return [.turnStarted(id: nil)]
        case "session.execution.succeeded":
            return endTurn(.completed, error: nil)
        case "session.execution.failed":
            return endTurn(.failed, error: data["error"]?["message"]?.string ?? String(localized: "OpenCode could not finish this turn."))
        case "session.execution.interrupted":
            return endTurn(.interrupted, error: nil)
        case "session.inbox.enqueued":
            if let id = data["inboxID"]?.string, let text = data["item"]?["payload"]?["text"]?.string { inbox[id] = text }
            return []
        case "session.inbox.cancelled":
            if let id = data["inboxID"]?.string { inbox[id] = nil }
            return []
        case "session.inbox.delivered":
            guard let id = data["inboxID"]?.string, let text = inbox.removeValue(forKey: id) else { return [] }
            return [.userMessage(id: id, text: text)]
        case "session.text.started", "session.reasoning.started":
            return []
        case "session.text.delta", "session.reasoning.delta":
            return stream(type, data, replacing: false)
        case "session.text.ended", "session.reasoning.ended":
            return stream(type, data, replacing: true)
        case "session.tool.input.started":
            guard let id = data["id"]?.string else { return [] }
            return updateTool(id, name: data["name"]?.string) { _ in }
        case "session.tool.called":
            guard let id = data["id"]?.string else { return [] }
            let input = data["input"]
            return updateTool(id, name: nil) { tool in
                tool.summary = Self.summary(name: tool.name, input: input)
                tool.detail = Self.detail(input)
            }
        case "session.tool.success":
            guard let id = data["id"]?.string else { return [] }
            return updateTool(id, name: nil) { tool in
                tool.state = .completed
                tool.output = Self.text(of: data["content"]) ?? tool.output
            }
        case "session.tool.failed":
            guard let id = data["id"]?.string else { return [] }
            return updateTool(id, name: nil) { tool in
                tool.state = .failed
                tool.output = [Self.text(of: data["content"]), data["error"]?["message"]?.string].compactMap { $0 }.joined(separator: "\n")
            }
        case "permission.asked":
            guard let (approval, request) = OpenCodeRuntimeApprovals.permission(data) else { return [] }
            return register([(approval, request)])
        case "permission.replied":
            return resolve(data["requestID"]?.string.map { [$0] } ?? [])
        case "form.created":
            guard let form = data["form"] else { return [] }
            return register(OpenCodeRuntimeApprovals.form(form))
        case "form.replied", "form.cancelled":
            guard let formID = data["id"]?.string else { return [] }
            answers[formID] = nil
            return resolve(pending.filter { $0.value.formID == formID }.keys.sorted())
        case "session.step.failed":
            guard data["error"]?["type"]?.string != "aborted" else { return [] }
            return data["error"]?["message"]?.string.map { [.notice($0)] } ?? []
        case "session.retry.scheduled":
            let attempt = data["attempt"]?.int ?? 1
            let reason = data["error"]?["message"]?.string ?? ""
            return [.notice(String(localized: "OpenCode is retrying (attempt \(attempt)): \(reason)"))]
        default:
            return []
        }
    }

    mutating func history(_ messages: [RuntimeJSON]) -> [AgentRuntimeEvent] {
        messages.flatMap { replay($0) }
    }

    mutating func reconcile(permissions: [RuntimeJSON], forms: [RuntimeJSON]) -> [AgentRuntimeEvent] {
        let current = permissions.compactMap(OpenCodeRuntimeApprovals.permission)
            + forms.flatMap(OpenCodeRuntimeApprovals.form).filter { approval, request in
                guard case .form(let formID, let field) = request else { return true }
                return answers[formID]?[field.key] == nil
            }
        let ids = Set(current.map(\.0.id))
        return resolve(pending.keys.filter { !ids.contains($0) }.sorted()) + register(current)
    }

    mutating func reconcile(running: Bool, outcome: String?, error: String?) -> [AgentRuntimeEvent] {
        if running, !isInTurn {
            isInTurn = true
            return [.turnStarted(id: nil)]
        }
        guard !running else { return [] }
        guard isInTurn else { return [.idle] }
        switch outcome {
        case "failed": return endTurn(.failed, error: error ?? String(localized: "OpenCode could not finish this turn."))
        case "interrupted": return endTurn(.interrupted, error: nil)
        default: return endTurn(.completed, error: nil)
        }
    }

    mutating func takePending(_ id: String) -> OpenCodeRuntimePending? {
        pending.removeValue(forKey: id)
    }

    mutating func restorePending(_ id: String, _ request: OpenCodeRuntimePending) {
        pending[id] = request
    }

    mutating func answer(_ formID: String, field: OpenCodeRuntimeFormField, with value: RuntimeJSON) -> [String: RuntimeJSON]? {
        answers[formID, default: [:]][field.key] = value
        guard !pending.values.contains(where: { $0.formID == formID }) else { return nil }
        return answers.removeValue(forKey: formID)
    }

    mutating func withdrawAnswer(_ formID: String, field: OpenCodeRuntimeFormField, from answers: [String: RuntimeJSON]) {
        var kept = answers
        kept[field.key] = nil
        if !kept.isEmpty { self.answers[formID] = kept }
    }

    mutating func forgetForm(_ formID: String) -> [String] {
        answers[formID] = nil
        let ids = pending.filter { $0.value.formID == formID }.keys.sorted()
        for id in ids { pending[id] = nil }
        return ids
    }

    mutating func clearPending() -> [AgentRuntimeEvent] {
        answers = [:]
        return resolve(pending.keys.sorted())
    }

    private mutating func endTurn(_ outcome: AgentTurnOutcome, error: String?) -> [AgentRuntimeEvent] {
        guard isInTurn else { return [] }
        isInTurn = false
        let resolved = clearPending()
        texts = [:]
        tools = [:]
        return resolved + [.turnEnded(id: nil, outcome: outcome, error: error)]
    }

    private mutating func register(_ approvals: [(AgentApproval, OpenCodeRuntimePending)]) -> [AgentRuntimeEvent] {
        approvals.compactMap { approval, request in
            guard pending[approval.id] == nil else { return nil }
            pending[approval.id] = request
            return .approvalRequested(approval)
        }
    }

    private mutating func resolve(_ ids: [String]) -> [AgentRuntimeEvent] {
        ids.compactMap { id in pending.removeValue(forKey: id).map { _ in .approvalResolved(id: id) } }
    }

    private mutating func stream(_ type: String, _ data: RuntimeJSON, replacing: Bool) -> [AgentRuntimeEvent] {
        guard let message = data["assistantMessageID"]?.string else { return [] }
        let isReasoning = type.hasPrefix("session.reasoning")
        let id = Self.contentID(message: message, reasoning: isReasoning, ordinal: data["ordinal"]?.int ?? 0)
        let text = replacing ? (data["text"]?.string ?? texts[id] ?? "") : (texts[id] ?? "") + (data["delta"]?.string ?? "")
        guard text != texts[id] else { return [] }
        texts[id] = text
        guard !text.isEmpty else { return [] }
        return [isReasoning ? .reasoning(id: id, text: text) : .assistantText(id: id, text: text)]
    }

    private mutating func updateTool(_ id: String, name: String?, _ change: (inout AgentRuntimeTool) -> Void) -> [AgentRuntimeEvent] {
        var tool = tools[id] ?? AgentRuntimeTool(id: id, name: name ?? "tool", summary: name ?? "", state: .running)
        if let name { tool.name = name }
        change(&tool)
        guard tool != tools[id] else { return [] }
        tools[id] = tool
        return [.tool(tool)]
    }

    private mutating func replay(_ message: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = message["id"]?.string else { return [] }
        switch message["type"]?.string {
        case "user":
            guard let text = message["text"]?.string else { return [] }
            return [.userMessage(id: id, text: text)]
        case "assistant":
            return replayAssistant(id, content: message["content"]?.array ?? [])
        case "shell":
            let tool = AgentRuntimeTool(id: id, name: "shell", summary: message["command"]?.string ?? "",
                                        detail: message["command"]?.string, output: message["output"]?["output"]?.string,
                                        state: Self.shellState(message["status"]?.string, exit: message["exit"]?.number))
            tools[id] = tool
            return [.tool(tool)]
        default:
            return []
        }
    }

    private mutating func replayAssistant(_ message: String, content: [RuntimeJSON]) -> [AgentRuntimeEvent] {
        var ordinals: [String: Int] = [:]
        return content.compactMap { part in
            switch part["type"]?.string {
            case "text", "reasoning":
                let isReasoning = part["type"]?.string == "reasoning"
                let kind = isReasoning ? "reasoning" : "text"
                let ordinal = ordinals[kind, default: 0]
                ordinals[kind] = ordinal + 1
                let id = Self.contentID(message: message, reasoning: isReasoning, ordinal: ordinal)
                let text = part["text"]?.string ?? ""
                texts[id] = text
                guard !text.isEmpty else { return nil }
                return isReasoning ? .reasoning(id: id, text: text) : .assistantText(id: id, text: text)
            case "tool":
                guard let tool = Self.tool(part) else { return nil }
                tools[tool.id] = tool
                return .tool(tool)
            default:
                return nil
            }
        }
    }

    static func contentID(message: String, reasoning: Bool, ordinal: Int) -> String {
        "\(message)#\(reasoning ? "reasoning" : "text")\(ordinal)"
    }

    static func tool(_ part: RuntimeJSON) -> AgentRuntimeTool? {
        guard let id = part["id"]?.string else { return nil }
        let name = part["name"]?.string ?? "tool"
        let state = part["state"]
        let input = state?["input"]
        let status: SessionMessage.ToolState = switch state?["status"]?.string {
        case "completed": .completed
        case "error": .failed
        default: .running
        }
        let output = [text(of: state?["content"]), status == .failed ? state?["error"]?["message"]?.string : nil]
            .compactMap { $0 }.joined(separator: "\n")
        return AgentRuntimeTool(id: id, name: name, summary: summary(name: name, input: input?.object == nil ? nil : input),
                                detail: detail(input?.object == nil ? nil : input), output: output.isEmpty ? nil : output, state: status)
    }

    static func summary(name: String, input: RuntimeJSON?) -> String {
        let keys = ["command", "path", "filePath", "file_path", "pattern", "url", "query", "description", "prompt"]
        if let value = keys.lazy.compactMap({ input?[$0]?.string }).first(where: { !$0.isEmpty }) { return value }
        if let question = input?["questions"]?[0]?["question"]?.string { return question }
        guard let object = input?.object else { return name }
        return object.keys.sorted().lazy.compactMap { object[$0]?.string }.first { !$0.isEmpty } ?? name
    }

    static func detail(_ input: RuntimeJSON?) -> String? {
        guard input?["command"]?.string != nil else { return nil }
        return input?["description"]?.string
    }

    static func text(of content: RuntimeJSON?) -> String? {
        let parts = content?.array?.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil } ?? []
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    private static func shellState(_ status: String?, exit: Double?) -> SessionMessage.ToolState {
        switch status {
        case "running": .running
        case "exited": exit == 0 ? .completed : .failed
        default: .failed
        }
    }
}

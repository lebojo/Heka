import Foundation

struct CodexRuntimeMapper: Sendable {
    struct Reply: Equatable, Sendable {
        let requestID: RuntimeJSON
        let result: RuntimeJSON?
        let events: [AgentRuntimeEvent]
    }

    private enum RequestKind: Equatable, Sendable {
        case command, fileChange, permissions(RuntimeJSON), questions([String]), elicitation
    }

    struct UnavailableModel: Equatable, Sendable {
        let turnID: String?
        let error: String?
    }

    private struct PendingRequest: Equatable, Sendable {
        let requestID: RuntimeJSON
        let kind: RequestKind
        let turnID: String?
        var answers: [String: String] = [:]
    }

    private static let outputLimit = 262_144
    private static let commandShells = ["/bin/zsh -lc ", "/bin/bash -lc ", "/bin/sh -c ", "bash -lc ", "zsh -lc "]

    private(set) var turnID: String?
    private(set) var hasHistory = false
    private(set) var unavailableModel: UnavailableModel?
    private var announcedTurnID: String?
    private var completedTurnID: String?
    private var texts: [String: String] = [:]
    private var summaries: [String: [Int: String]] = [:]
    private var tools: [String: AgentRuntimeTool] = [:]
    private var requests: [String: PendingRequest] = [:]
    private var approvalIDs: [String: [String]] = [:]
    private var hiddenEcho: String?
    private var hiddenItems: Set<String> = []

    var pendingApprovals: [String] { requests.keys.sorted() }

    mutating func expectTurn(_ id: String) {
        guard completedTurnID != id else { return }
        turnID = id
    }

    mutating func takeUnavailableModel() -> UnavailableModel? {
        defer { unavailableModel = nil }
        return unavailableModel
    }

    mutating func hideEcho(of text: String) {
        hiddenEcho = text
    }

    mutating func map(_ message: RuntimeRPCMessage) -> [AgentRuntimeEvent] {
        switch message {
        case .notification(let method, let params): notification(method, params)
        case .request(let id, let method, let params): request(id: id, method: method, params: params)
        }
    }

    mutating func history(_ turns: [RuntimeJSON]) -> [AgentRuntimeEvent] {
        if !turns.isEmpty { hasHistory = true }
        let events = turns.filter { !Self.isUnavailableModel($0["error"]) }.flatMap { turn in
            let finished = turn["status"]?.string == "completed"
            return (turn["items"]?.array ?? []).flatMap { item($0) }.map { event in
                guard case .tool(var tool) = event, Self.isUnfinished(tool, in: turn, finished: finished) else { return event }
                tool.state = .failed
                return .tool(tool)
            }
        }
        tools = [:]
        return events
    }

    mutating func reply(to approvalID: String, with response: AgentApprovalResponse) throws -> Reply {
        guard var pending = requests[approvalID] else { throw AgentRuntimeError.unknownApproval }
        let key = pending.requestID.compactText
        switch (pending.kind, response) {
        case (.questions(let questions), .answer(let text)):
            pending.answers[Self.questionID(of: approvalID, in: questions) ?? ""] = text
            requests[approvalID] = nil
            let remaining = approvalIDs[key, default: []].filter { requests[$0] != nil }
            remaining.forEach { requests[$0]?.answers.merge(pending.answers) { $1 } }
            guard remaining.isEmpty else { return Reply(requestID: pending.requestID, result: nil, events: [.approvalResolved(id: approvalID)]) }
            approvalIDs[key] = nil
            return Reply(requestID: pending.requestID, result: Self.answers(pending.answers, questions: questions), events: [.approvalResolved(id: approvalID)])
        case (.questions(let questions), .decision):
            let ids = resolveAll(key)
            return Reply(requestID: pending.requestID, result: Self.answers([:], questions: questions), events: ids.map { .approvalResolved(id: $0) })
        case (_, .answer):
            throw AgentRuntimeError.protocolError(String(localized: "This request needs a decision, not an answer."))
        case (let kind, .decision(let decision)):
            let ids = resolveAll(key)
            return Reply(requestID: pending.requestID, result: Self.result(for: kind, decision: decision), events: ids.map { .approvalResolved(id: $0) })
        }
    }

    mutating func withdrawAll() -> [AgentRuntimeEvent] {
        let ids = pendingApprovals
        requests = [:]
        approvalIDs = [:]
        return ids.map { .approvalResolved(id: $0) }
    }

    mutating func interruptedByExit(_ error: String?) -> [AgentRuntimeEvent] {
        var events = withdrawAll()
        if let turnID { events.append(.turnEnded(id: turnID, outcome: .failed, error: error)) }
        turnID = nil
        return events
    }

    private mutating func notification(_ method: String, _ params: RuntimeJSON) -> [AgentRuntimeEvent] {
        switch method {
        case "turn/started":
            guard let id = params["turn"]?["id"]?.string else { return [] }
            turnID = id
            guard announcedTurnID != id else { return [] }
            announcedTurnID = id
            return [.turnStarted(id: id)]
        case "turn/completed":
            return turnCompleted(params["turn"] ?? .null)
        case "item/started", "item/completed":
            return item(params["item"] ?? .null)
        case "item/agentMessage/delta", "item/plan/delta":
            guard let id = params["itemId"]?.string, let delta = params["delta"]?.string else { return [] }
            texts[id, default: ""] += delta
            return [.assistantText(id: id, text: texts[id] ?? "")]
        case "item/reasoning/summaryTextDelta":
            guard let id = params["itemId"]?.string, let delta = params["delta"]?.string else { return [] }
            summaries[id, default: [:]][params["summaryIndex"]?.int ?? 0, default: ""] += delta
            return [.reasoning(id: id, text: Self.joined(summaries[id] ?? [:]))]
        case "item/commandExecution/outputDelta":
            guard let id = params["itemId"]?.string, let delta = params["delta"]?.string, var tool = tools[id] else { return [] }
            tool.output = Self.capped((tool.output ?? "") + delta)
            tools[id] = tool
            return [.tool(tool)]
        case "error":
            guard params["willRetry"]?.bool == true, let message = params["error"]?["message"]?.string else { return [] }
            return [.notice(message)]
        case "thread/closed":
            return settle()
        case "serverRequest/resolved":
            guard let id = params["requestId"] else { return [] }
            return resolveAll(id.compactText).map { .approvalResolved(id: $0) }
        default:
            return []
        }
    }

    private mutating func settle() -> [AgentRuntimeEvent] {
        guard turnID != nil else { return [] }
        let abandoned: [AgentRuntimeEvent] = tools.values
            .filter { $0.state == .running }
            .sorted { $0.id < $1.id }
            .map { tool in
                var tool = tool
                tool.state = .failed
                return .tool(tool)
            }
        let events = withdrawAll() + abandoned + [.idle]
        completedTurnID = turnID
        turnID = nil
        texts = [:]
        summaries = [:]
        tools = [:]
        return events
    }

    private mutating func turnCompleted(_ turn: RuntimeJSON) -> [AgentRuntimeEvent] {
        let id = turn["id"]?.string ?? turnID
        let outcome: AgentTurnOutcome = switch turn["status"]?.string {
        case "failed": .failed
        case "interrupted": .interrupted
        default: .completed
        }
        let error = turn["error"]
        let modelUnavailable = outcome == .failed && Self.isUnavailableModel(error)
        let stale = requests.filter { $0.value.turnID == id }.map(\.key)
        stale.forEach { requests[$0] = nil }
        if turnID == id { turnID = nil }
        completedTurnID = id
        hasHistory = true
        let message = error?["message"]?.string
        let abandoned: [AgentRuntimeEvent] = outcome == .completed ? [] : tools.values
            .filter { $0.state == .running }
            .sorted { $0.id < $1.id }
            .map { tool in
                var tool = tool
                tool.state = .failed
                return .tool(tool)
            }
        texts = [:]
        summaries = [:]
        tools = [:]
        let resolved: [AgentRuntimeEvent] = stale.sorted().map { .approvalResolved(id: $0) }
        guard !modelUnavailable else {
            unavailableModel = UnavailableModel(turnID: id, error: message)
            return resolved + abandoned
        }
        return resolved + abandoned + [.turnEnded(id: id, outcome: outcome, error: outcome == .completed ? nil : message)]
    }

    private mutating func item(_ item: RuntimeJSON) -> [AgentRuntimeEvent] {
        guard let id = item["id"]?.string, let type = item["type"]?.string else { return [] }
        switch type {
        case "userMessage":
            let text = Self.userText(item["content"])
            if hiddenItems.contains(id) { return [] }
            if let hiddenEcho, hiddenEcho == text {
                self.hiddenEcho = nil
                hiddenItems.insert(id)
                return []
            }
            return text.isEmpty ? [] : [.userMessage(id: id, text: text)]
        case "agentMessage", "plan":
            let text = item["text"]?.string ?? ""
            guard !text.isEmpty || texts[id] != nil else { return [] }
            if !text.isEmpty { texts[id] = text }
            return [.assistantText(id: id, text: texts[id] ?? "")]
        case "reasoning":
            let summary = (item["summary"]?.array ?? []).compactMap(\.string)
            if !summary.isEmpty { summaries[id] = Dictionary(uniqueKeysWithValues: summary.enumerated().map { ($0.offset, $0.element) }) }
            let text = Self.joined(summaries[id] ?? [:])
            return text.isEmpty ? [] : [.reasoning(id: id, text: text)]
        default:
            guard var tool = Self.tool(item, id: id, type: type) else { return [] }
            if tool.output == nil, tool.state == .running { tool.output = tools[id]?.output }
            tools[id] = tool
            return [.tool(tool)]
        }
    }

    private mutating func request(id: RuntimeJSON, method: String, params: RuntimeJSON) -> [AgentRuntimeEvent] {
        let key = id.compactText
        let turn = params["turnId"]?.string
        let itemID = params["itemId"]?.string
        let reason = params["reason"]?.string
        let allDecisions: [AgentApproval.Decision] = [.allowOnce, .allowForSession, .deny, .cancel]
        let approvals: [(AgentApproval, RequestKind)]
        switch method {
        case "item/commandExecution/requestApproval":
            let command = params["command"]?.string ?? itemID.flatMap { tools[$0]?.detail }
            approvals = [(AgentApproval(id: key, kind: .command, title: String(localized: "Run this command?"), detail: reason,
                                        command: command.map(Self.displayCommand), paths: params["cwd"]?.string.map { [$0] } ?? [],
                                        decisions: allDecisions, toolCallID: itemID), .command)]
        case "item/fileChange/requestApproval":
            let tool = itemID.flatMap { tools[$0] }
            let paths = tool.map { $0.summary.components(separatedBy: ", ") } ?? []
            approvals = [(AgentApproval(id: key, kind: .fileChange, title: String(localized: "Apply these changes?"), detail: reason,
                                        paths: params["grantRoot"]?.string.map { paths + [$0] } ?? paths, diff: tool?.detail,
                                        decisions: allDecisions, toolCallID: itemID), .fileChange)]
        case "item/permissions/requestApproval":
            let permissions = params["permissions"] ?? .object([:])
            approvals = [(AgentApproval(id: key, kind: .permission, title: String(localized: "Grant more permissions?"),
                                        detail: [reason, Self.permissionSummary(permissions)].compactMap { $0 }.joined(separator: "\n"),
                                        paths: params["cwd"]?.string.map { [$0] } ?? [], decisions: [.allowOnce, .allowForSession, .deny],
                                        toolCallID: itemID), .permissions(permissions))]
        case "item/tool/requestUserInput":
            let questions = params["questions"]?.array ?? []
            let ids = questions.enumerated().map { $0.element["id"]?.string ?? "\($0.offset)" }
            approvals = zip(questions, ids).map { question, questionID in
                let items = question["options"]?.array ?? []
                let options = items.compactMap { $0["label"]?.string }
                let details = items.reduce(into: [String: String]()) { details, option in
                    guard let label = option["label"]?.string, let text = option["description"]?.string, !text.isEmpty else { return }
                    details[label] = text
                }
                let approval = AgentApproval(id: questions.count == 1 ? key : "\(key)#\(questionID)", kind: .question,
                                             title: question["question"]?.string ?? "", detail: question["header"]?.string,
                                             choices: options, allowsFreeform: question["isOther"]?.bool == true || options.isEmpty,
                                             decisions: [.cancel], toolCallID: itemID, choiceDetails: details.isEmpty ? nil : details)
                return (approval, .questions(ids))
            }
        case "mcpServer/elicitation/request":
            let url = params["mode"]?.string == "url" ? params["url"]?.string : nil
            approvals = [(AgentApproval(id: key, kind: .permission, title: params["message"]?.string ?? "",
                                        detail: [params["serverName"]?.string, url].compactMap { $0 }.joined(separator: "\n"),
                                        decisions: url == nil ? [.deny, .cancel] : [.allowOnce, .deny, .cancel]), .elicitation)]
        default:
            return []
        }
        approvalIDs[key] = approvals.map(\.0.id)
        approvals.forEach { requests[$0.0.id] = PendingRequest(requestID: id, kind: $0.1, turnID: turn) }
        return approvals.map { .approvalRequested($0.0) }
    }

    private mutating func resolveAll(_ requestKey: String) -> [String] {
        let ids = (approvalIDs.removeValue(forKey: requestKey) ?? []).filter { requests[$0] != nil }
        ids.forEach { requests[$0] = nil }
        return ids
    }

    static func tool(_ item: RuntimeJSON, id: String, type: String) -> AgentRuntimeTool? {
        let state = toolState(item)
        switch type {
        case "commandExecution":
            let command = item["command"]?.string ?? ""
            return AgentRuntimeTool(id: id, name: "exec_command", summary: displayCommand(command), detail: command,
                                    output: item["aggregatedOutput"]?.string.map(capped), state: state)
        case "fileChange":
            let changes = item["changes"]?.array ?? []
            let paths = changes.compactMap { $0["path"]?.string }
            let diff = changes.compactMap { change in change["diff"]?.string.map { "\(change["path"]?.string ?? "")\n\($0)" } }
            return AgentRuntimeTool(id: id, name: "apply_patch", summary: paths.joined(separator: ", "),
                                    detail: diff.isEmpty ? nil : diff.joined(separator: "\n"), output: nil, state: state)
        case "mcpToolCall":
            let output = item["error"]?["message"]?.string ?? item["result"]?["content"]?.array.map(contentText)
            return AgentRuntimeTool(id: id, name: "\(item["server"]?.string ?? "mcp").\(item["tool"]?.string ?? "")",
                                    summary: argumentsSummary(item["arguments"]), detail: item["arguments"]?.compactText,
                                    output: output, state: state)
        case "dynamicToolCall":
            return AgentRuntimeTool(id: id, name: item["tool"]?.string ?? type, summary: argumentsSummary(item["arguments"]),
                                    detail: item["arguments"]?.compactText, output: item["contentItems"]?.array.map(contentText), state: state)
        case "webSearch":
            let action = item["action"]
            let summary = item["query"]?.string ?? action?["query"]?.string ?? action?["url"]?.string ?? ""
            return AgentRuntimeTool(id: id, name: "web_search", summary: summary, state: state)
        case "imageView":
            return AgentRuntimeTool(id: id, name: "view_image", summary: item["path"]?.string ?? "", state: .completed)
        case "collabAgentToolCall":
            return AgentRuntimeTool(id: id, name: item["tool"]?.string ?? type, summary: item["prompt"]?.string ?? "", state: state)
        default:
            return nil
        }
    }

    private static func isUnavailableModel(_ error: RuntimeJSON?) -> Bool {
        error?["codexErrorInfo"]?.string == "modelNotFound"
    }

    private static func isUnfinished(_ tool: AgentRuntimeTool, in turn: RuntimeJSON, finished: Bool) -> Bool {
        if tool.state == .running { return true }
        guard !finished, tool.state == .completed, tool.name == "exec_command" else { return false }
        let item = (turn["items"]?.array ?? []).first { $0["id"]?.string == tool.id }
        return item?["exitCode"]?.int == nil
    }

    private static func toolState(_ item: RuntimeJSON) -> SessionMessage.ToolState {
        switch item["status"]?.string {
        case "inProgress": .running
        case "failed", "declined": .failed
        case "completed":
            if let exit = item["exitCode"]?.int, exit != 0 { .failed }
            else if item["success"]?.bool == false { .failed }
            else { .completed }
        default: item["status"] == nil ? .completed : .running
        }
    }

    static func displayCommand(_ command: String) -> String {
        guard let shell = commandShells.first(where: command.hasPrefix) else { return command }
        let body = String(command.dropFirst(shell.count))
        guard body.count >= 2, let quote = body.first, quote == "'" || quote == "\"", body.last == quote else { return body }
        return String(body.dropFirst().dropLast())
    }

    private static func userText(_ content: RuntimeJSON?) -> String {
        (content?.array ?? []).compactMap { input in
            switch input["type"]?.string {
            case "text": input["text"]?.string
            case "localImage", "localAudio", "mention", "skill": input["path"]?.string
            case "image", "audio": input["url"]?.string
            default: nil
            }
        }.joined(separator: "\n")
    }

    private static func contentText(_ content: [RuntimeJSON]) -> String {
        content.map { $0["text"]?.string ?? $0.compactText }.joined(separator: "\n")
    }

    private static func argumentsSummary(_ arguments: RuntimeJSON?) -> String {
        guard let object = arguments?.object else { return arguments?.compactText ?? "" }
        return object.keys.sorted().compactMap { object[$0]?.string }.first ?? arguments?.compactText ?? ""
    }

    private static func permissionSummary(_ permissions: RuntimeJSON) -> String? {
        guard let object = permissions.object?.filter({ !$0.value.isNull }), !object.isEmpty else { return nil }
        return RuntimeJSON.object(object).compactText
    }

    private static func joined(_ parts: [Int: String]) -> String {
        parts.keys.sorted().compactMap { parts[$0] }.joined(separator: "\n\n")
    }

    private static func capped(_ text: String) -> String {
        guard text.utf8.count > outputLimit else { return text }
        return String(decoding: Data(text.utf8).suffix(outputLimit), as: UTF8.self)
    }

    private static func questionID(of approvalID: String, in questions: [String]) -> String? {
        guard questions.count > 1 else { return questions.first }
        return approvalID.split(separator: "#", maxSplits: 1).last.map(String.init)
    }

    private static func answers(_ answers: [String: String], questions: [String]) -> RuntimeJSON {
        .object(["answers": .object(Dictionary(uniqueKeysWithValues: questions.map { id in
            (id, RuntimeJSON.object(["answers": .array(answers[id].map { [.string($0)] } ?? [])]))
        }))])
    }

    private static func result(for kind: RequestKind, decision: AgentApproval.Decision) -> RuntimeJSON {
        switch kind {
        case .command, .fileChange:
            let value: RuntimeJSON = switch decision {
            case .allowOnce: "accept"
            case .allowForSession: "acceptForSession"
            case .deny: "decline"
            case .cancel: "cancel"
            }
            return ["decision": value]
        case .permissions(let requested):
            let granted = decision == .allowOnce || decision == .allowForSession
            let profile = granted ? RuntimeJSON.object(requested.object?.filter { !$0.value.isNull } ?? [:]) : .object([:])
            return ["permissions": profile, "scope": decision == .allowForSession ? "session" : "turn"]
        case .elicitation:
            let action: RuntimeJSON = switch decision {
            case .allowOnce, .allowForSession: "accept"
            case .deny: "decline"
            case .cancel: "cancel"
            }
            return ["action": action, "content": nil, "_meta": nil]
        case .questions(let questions):
            return answers([:], questions: questions)
        }
    }
}

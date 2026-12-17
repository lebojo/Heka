import Foundation

@MainActor struct CoordinationService {
    private enum MessageWait {
        case message(CoordinationMessage)
        case closed(String)
    }

    private enum TaskWait: Equatable {
        case blocked(task: String, dependency: String)
        case finished
        case removed
        case closed
    }

    let store: WorkspaceStore
    let sendNotice: @MainActor (UUID, String) async -> String?

    private var coordination: CoordinationStore { store.coordination }

    func adopt(_ child: UUID, by caller: UUID?) {
        guard let caller, caller != child else { return }
        coordination.mutate { $0.parents[child] = caller }
    }

    func execute(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        guard let options = request.coordination else { throw WorkspaceError(message: String(localized: "Invalid request.")) }
        let caller = try callerTerminal(of: request, scope: scope)
        switch request.action {
        case "message.send": return try await send(request, options, from: caller, scope: scope)
        case "message.inbox": return try inbox(request, options, of: caller, scope: scope)
        case "message.wait": return try await waitForMessage(request, options, caller: caller, scope: scope)
        case "message.reply": return try await reply(request, options, from: caller, scope: scope)
        case "ask": return try await ask(request, options, from: caller, scope: scope)
        case "task.create": return try createTask(request, options, by: caller, scope: scope)
        case "task.list": return list(options, for: caller)
        case "task.update": return try updateTask(options, by: caller)
        case "task.wait": return try await waitForTasks(request, options, caller: caller, scope: scope)
        default: throw WorkspaceError(message: String(localized: "Unknown command: \(request.action)"))
        }
    }

    private func callerTerminal(of request: BridgeRequest, scope: BridgeScope) throws -> UUID {
        guard let id = request.callerTerminalID, exists(id, scope: scope) else {
            throw WorkspaceError(message: String(localized: "Run this command from a Heka terminal: messages and tasks belong to the terminal that runs it."))
        }
        return id
    }

    private func exists(_ id: UUID, scope: BridgeScope) -> Bool {
        guard let context = scope.context(store.context(for: id)) else { return false }
        return !context.isFloating
    }

    private func existingTerminal(_ id: UUID, scope: BridgeScope) throws -> UUID {
        guard exists(id, scope: scope) else { throw WorkspaceError(message: String(localized: "Terminal not found among the terminals this one can reach (its own workspace or environment). Get its UUID with heka list.")) }
        return id
    }

    private func party(_ reference: String, caller: UUID, scope: BridgeScope) throws -> CoordinationParty {
        switch reference {
        case "user": return .user
        case "parent": return CoordinationParty(coordination.state.parents[caller])
        default:
            guard let id = UUID(uuidString: reference) else { throw WorkspaceError(message: String(localized: "Invalid terminal UUID.")) }
            guard id != caller else { throw WorkspaceError(message: String(localized: "This is the current terminal. Pass the UUID of another terminal.")) }
            return .terminal(try existingTerminal(id, scope: scope))
        }
    }

    private func requireThread(_ thread: UUID?, caller: UUID) throws {
        guard let thread, !coordination.state.messages(involving: [caller]).contains(where: { $0.thread == thread }) else { return }
        throw WorkspaceError(message: String(localized: "Thread not found among this terminal’s messages. Get its id with heka message inbox."))
    }

    private func name(of terminal: UUID) -> String {
        store.context(for: terminal)?.terminal.name ?? String(terminal.uuidString.prefix(8))
    }

    private func isAlive(_ request: BridgeRequest, caller: UUID, scope: BridgeScope) -> Bool {
        (request.callerProcessID.map(AgentCLI.isRunning) ?? true) && exists(caller, scope: scope)
    }

    private func send(_ request: BridgeRequest, _ options: CoordinationRequest, from caller: UUID, scope: BridgeScope) async throws -> BridgeResponse {
        let recipient = try party(options.peer ?? "parent", caller: caller, scope: scope)
        try requireThread(options.thread, caller: caller)
        let sent = try coordination.mutate {
            try $0.send(from: caller, to: recipient.terminalID, kind: options.kind ?? .info, text: request.text ?? "", thread: options.thread)
        }
        var response = BridgeResponse(ok: true, terminalID: recipient.terminalID)
        response.sent = CoordinationMessageReport(sent)
        if options.nudge == true { await nudge(recipient.terminalID, from: caller, in: &response) }
        if let note = idleRecipientNote(recipient.terminalID) { response.message = [response.message, note].compactMap { $0 }.joined(separator: " ") }
        return response
    }

    private func idleRecipientNote(_ recipient: UUID?) -> String? {
        guard let recipient, store.sessions.runningAgents[recipient] == nil else { return nil }
        return String(localized: "Note: no agent is running in the recipient terminal, so nobody may read this message. Use --to user to ask the person in Heka.")
    }

    private func reply(_ request: BridgeRequest, _ options: CoordinationRequest, from caller: UUID, scope: BridgeScope) async throws -> BridgeResponse {
        guard let messageID = options.messageID,
              let original = coordination.state.inbox(of: caller).first(where: { $0.id == messageID }) else {
            throw WorkspaceError(message: String(localized: "Message not found in this terminal’s inbox. Get its id with heka message inbox."))
        }
        if let sender = original.from, !exists(sender, scope: scope) {
            throw WorkspaceError(message: String(localized: "The terminal that sent this message was closed."))
        }
        let sent = try coordination.mutate { try $0.reply(to: messageID, from: caller, text: request.text ?? "") }
        var response = BridgeResponse(ok: true, terminalID: sent.to)
        response.sent = CoordinationMessageReport(sent)
        if options.nudge == true { await nudge(sent.to, from: caller, in: &response) }
        return response
    }

    private func inbox(_ request: BridgeRequest, _ options: CoordinationRequest, of caller: UUID, scope: BridgeScope) throws -> BridgeResponse {
        let target = try existingTerminal(request.terminalID ?? caller, scope: scope)
        guard target == caller || coordination.state.lineage(of: target).contains(caller) else {
            throw WorkspaceError(message: String(localized: "You can read the inbox of this terminal or of the terminals it started, not of another one."))
        }
        let messages = coordination.state.inbox(of: target, unread: options.unread == true, thread: options.thread)
        if target == caller, !messages.isEmpty {
            coordination.mutate { $0.markRead(Set(messages.map(\.id)), in: caller) }
        }
        var response = BridgeResponse(ok: true, terminalID: target)
        response.inbox = messages.map(CoordinationMessageReport.init)
        return response
    }

    private func waitForMessage(_ request: BridgeRequest, _ options: CoordinationRequest, caller: UUID, scope: BridgeScope) async throws -> BridgeResponse {
        let sender = try options.peer.map { try party($0, caller: caller, scope: scope) }
        let timeout = request.timeoutSeconds ?? TerminalWait.defaultTimeout
        let kinds = options.kind.map { Set([$0]) } ?? []
        let outcome = await coordination.wait(timeout: timeout) { () -> MessageWait? in
            if let message = coordination.state.nextUnread(for: caller, from: sender, kinds: kinds) { return .message(message) }
            if !isAlive(request, caller: caller, scope: scope) { return .closed(String(localized: "The terminal that waits was closed.")) }
            if let id = sender?.terminalID, !exists(id, scope: scope) { return .closed(String(localized: "The terminal it waits for was closed.")) }
            return nil
        }
        switch outcome {
        case .message(let message):
            coordination.mutate { $0.markRead([message.id], in: caller) }
            var response = BridgeResponse(ok: true)
            response.received = CoordinationMessageReport(message)
            return response
        case .closed(let message):
            return BridgeResponse(ok: false, message: message, reason: "terminal-closed")
        case nil:
            return BridgeResponse(ok: false, message: String(localized: "No message arrived within \(Int(timeout)) seconds."), reason: "timeout")
        }
    }

    private func ask(_ request: BridgeRequest, _ options: CoordinationRequest, from caller: UUID, scope: BridgeScope) async throws -> BridgeResponse {
        var recipient = try party(options.peer ?? "parent", caller: caller, scope: scope)
        var routing: String?
        if (options.peer ?? "parent") == "parent", let parent = recipient.terminalID, store.sessions.runningAgents[parent] == nil {
            recipient = .user
            routing = String(localized: "The parent terminal runs no agent, so the question went to the user’s inbox in Heka.")
        }
        try requireThread(options.thread, caller: caller)
        let question = try coordination.mutate {
            try $0.send(from: caller, to: recipient.terminalID, kind: .question, text: request.text ?? "", thread: options.thread)
        }
        var response = BridgeResponse(ok: true, terminalID: recipient.terminalID)
        response.sent = CoordinationMessageReport(question)
        if options.nudge == true { await nudge(recipient.terminalID, from: caller, in: &response) }
        let timeout = request.timeoutSeconds ?? CoordinationWait.askTimeout
        let outcome = await coordination.wait(timeout: timeout) { () -> MessageWait? in
            if let answer = coordination.state.answer(to: question.id, for: caller) { return .message(answer) }
            if !isAlive(request, caller: caller, scope: scope) { return .closed(String(localized: "The terminal that asks was closed.")) }
            if let id = recipient.terminalID, !exists(id, scope: scope) { return .closed(String(localized: "The terminal that was asked was closed.")) }
            return nil
        }
        switch outcome {
        case .message(let answer):
            coordination.mutate { $0.markRead([answer.id], in: caller) }
            response.received = CoordinationMessageReport(answer)
        case .closed(let message):
            response.ok = false
            response.message = message
            response.reason = "terminal-closed"
        case nil:
            response.ok = false
            response.message = [String(localized: "No answer within \(Int(timeout)) seconds. The question stays pending: its answer will appear in heka message inbox."), idleRecipientNote(recipient.terminalID)]
                .compactMap { $0 }.joined(separator: " ")
            response.reason = "timeout"
        }
        if let routing { response.message = [routing, response.message].compactMap { $0 }.joined(separator: " ") }
        return response
    }

    private func nudge(_ recipient: UUID?, from sender: UUID, in response: inout BridgeResponse) async {
        response.nudged = false
        guard let recipient else {
            response.message = String(localized: "Not nudged: the user reads it in Heka.")
            return
        }
        let notice = "heka: new message from \(CoordinationCommand.oneLine(name(of: sender))), run `heka message inbox`"
        if let reason = await sendNotice(recipient, notice) {
            response.message = reason
        } else {
            response.nudged = true
        }
    }

    private func createTask(_ request: BridgeRequest, _ options: CoordinationRequest, by caller: UUID, scope: BridgeScope) throws -> BridgeResponse {
        let assignee = try options.assignee.map { try existingTerminal($0, scope: scope) }
        if let assignee, !coordination.state.descendants(of: caller).contains(assignee) {
            throw WorkspaceError(message: String(localized: "A task can only be assigned to a terminal this one started: only those terminals see its board. Start the worker with heka terminal create or heka agent create first."))
        }
        let task = try coordination.mutate {
            try $0.createTask(board: caller, title: options.title ?? "", dependsOn: options.dependsOn ?? [], assignee: assignee, isGate: options.gate == true)
        }
        var response = BridgeResponse(ok: true)
        response.tasks = [task]
        return response
    }

    private func list(_ options: CoordinationRequest, for caller: UUID) -> BridgeResponse {
        let state = coordination.state
        var response = BridgeResponse(ok: true)
        if options.tree == true {
            response.tree = state.lineage(of: caller).filter { state.boards[$0] != nil }
                .map { state.tree(of: $0, name: name(of:)) }.joined(separator: "\n")
        } else {
            response.tasks = state.tasks(visibleTo: caller)
        }
        return response
    }

    private func updateTask(_ options: CoordinationRequest, by caller: UUID) throws -> BridgeResponse {
        guard let id = options.taskIDs?.first else { throw WorkspaceError(message: String(localized: "Invalid request.")) }
        let task = try coordination.mutate { try $0.updateTask(id, by: caller, status: options.status, note: options.note) }
        var response = BridgeResponse(ok: true)
        response.tasks = [task]
        if task.status.isFinished { response.unblocked = coordination.state.newlyReady(after: [id]) }
        return response
    }

    private func waitForTasks(_ request: BridgeRequest, _ options: CoordinationRequest, caller: UUID, scope: BridgeScope) async throws -> BridgeResponse {
        let start = coordination.state
        let ids = options.taskIDs ?? (start.boards[caller] ?? []).map(\.id)
        guard !ids.isEmpty else { throw WorkspaceError(message: String(localized: "This terminal has no tasks to wait for. Create them with heka task create.")) }
        if let unknown = ids.first(where: { start.task($0, visibleTo: caller) == nil }) {
            throw WorkspaceError(message: String(localized: "Unknown task: \(unknown.uuidString). Get its id with heka task list."))
        }
        let readyAtStart = Set(start.tasks(visibleTo: caller).filter { $0.ready == true }.map(\.id))
        let unfinishedAtStart = Set(ids.filter { start.task($0, visibleTo: caller)?.status.isFinished == false })
        let timeout = request.timeoutSeconds ?? TerminalWait.defaultTimeout
        let outcome = await coordination.wait(timeout: timeout) { () -> TaskWait? in
            let state = coordination.state
            let current = ids.compactMap { state.task($0, visibleTo: caller) }
            if ids.contains(where: { unfinishedAtStart.contains($0) && !current.map(\.id).contains($0) }) { return .removed }
            let isDone = options.returnsOnFirst == true
                ? unfinishedAtStart.isEmpty || current.contains { unfinishedAtStart.contains($0.id) && $0.status.isFinished }
                : current.allSatisfy { $0.status.isFinished }
            if let blocked = current.lazy.filter({ unfinishedAtStart.contains($0.id) && !$0.status.isFinished }).compactMap({ state.failedDependency(of: $0) }).first {
                return .blocked(task: blocked.task.title, dependency: blocked.dependency.title)
            }
            if isDone { return .finished }
            return isAlive(request, caller: caller, scope: scope) ? nil : .closed
        }
        let described = coordination.state.tasks(visibleTo: caller)
        var response = BridgeResponse(ok: outcome == .finished)
        response.tasks = described.filter { ids.contains($0.id) }
        response.unblocked = described.filter { $0.ready == true && !readyAtStart.contains($0.id) }
        switch outcome {
        case .finished: break
        case .blocked(let task, let dependency):
            response.message = String(localized: "“\(task)” can’t run: its dependency “\(dependency)” failed. Fix or recreate the dependency, then wait again.")
            response.reason = "dependency-failed"
        case .removed:
            response.message = String(localized: "A task was removed because the terminal that owned its board was closed.")
            response.reason = "task-removed"
        case .closed:
            response.message = String(localized: "The terminal that waits was closed.")
            response.reason = "terminal-closed"
        case nil:
            response.message = String(localized: "Some tasks are still unfinished after \(Int(timeout)) seconds.")
            response.reason = "timeout"
        }
        return response
    }
}

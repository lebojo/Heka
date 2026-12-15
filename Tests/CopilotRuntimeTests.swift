import Foundation

actor CopilotEventLog {
    private(set) var events: [AgentRuntimeEvent] = []
    private(set) var ended = false

    func add(_ event: AgentRuntimeEvent) { events.append(event) }
    func end() { ended = true }
    func count() -> Int { events.count }
}

@main struct CopilotRuntimeTests {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "fixtures/runtime/copilot")

    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: message, code: 1) }
    }

    static func main() async throws {
        try mapsLiveFixture()
        try replaysHistoryFixture()
        try mapsSyntheticEvents()
        try encodesApprovals()
        try readsSessionLocks()
        try await drivesFakeServer()
        try await reportsAndSwitchesOptions()
        try await switchesModes()
        try await refusesOtherProtocols()
        try mapsPanelFixtures()
        try mapsSyntheticPanels()
        try plansPanelRequests()
        try await drivesPanels()
        print("PASS Copilot runtime")
    }

    static func liveEvents() throws -> [RuntimeJSON] {
        let text = try String(contentsOf: fixtures.appending(path: "live.jsonl"), encoding: .utf8)
        return try text.split(whereSeparator: \.isNewline).map { try RuntimeJSON(data: Data($0.utf8)) }
    }

    static func lastText(_ events: [AgentRuntimeEvent], id: String) -> String? {
        events.reversed().lazy.compactMap { event -> String? in
            if case .assistantText(id, let text) = event { text } else { nil }
        }.first
    }

    static func tools(_ events: [AgentRuntimeEvent]) -> [AgentRuntimeTool] {
        events.compactMap { if case .tool(let tool) = $0 { tool } else { nil } }
    }

    static func mapsLiveFixture() throws {
        var mapper = CopilotRuntimeMapper()
        let events = try liveEvents().flatMap { mapper.map($0) }
        let starts = events.compactMap { if case .turnStarted(let id) = $0 { id } else { nil } }
        try require(starts == ["f10ac68f-3985-4b89-bac8-e56fc5a99362", "7a4c825f-0edd-4f9a-8ad2-9309c3c76780", "b935e13e-0f84-4a56-b1f3-18dcf7493df2"],
                    "one turn per prompt, not per model call: \(starts)")
        let outcomes = events.compactMap { if case .turnEnded(_, let outcome, nil) = $0 { outcome } else { nil } }
        try require(outcomes == [.completed, .completed, .interrupted], "turn outcomes \(outcomes)")
        let users = events.compactMap { if case .userMessage(_, let text) = $0 { text } else { nil } }
        try require(users.count == 3 && users[0] == "reply ok", "user messages \(users)")
        try require(lastText(events, id: "0eb7452f-a82c-43c1-9775-355202e2cc9a") == "ok", "first reply")
        try require(lastText(events, id: "d3d96b51-4bb9-47bc-b0f2-b75ae182ce88") == "I ran `touch x` in the current directory. It exited with code 0.",
                    "deltas accumulate to the final text")
        let essay = events.compactMap { if case .assistantText("eb1124ed-999f-459e-af6c-ca277e2d2384", let text) = $0 { text } else { nil } }
        try require(essay.count == 39 && zip(essay, essay.dropFirst()).allSatisfy { $1.hasPrefix($0) }, "interrupted text streams as a growing prefix")
        let touch = tools(events)
        try require(touch.map(\.state) == [.running, .completed], "tool states \(touch.map(\.state))")
        try require(touch.allSatisfy { $0.id == "toolu_01RyooMhfnEFhVq86jGFWj45" && $0.name == "bash" && $0.summary == "touch x" }, "tool identity")
        try require(touch.last?.output == "<shellId: 0 completed with exit code 0>", "tool output \(touch.last?.output ?? "nil")")
        let approvals = events.compactMap { if case .approvalRequested(let approval) = $0 { approval } else { nil } }
        try require(approvals.count == 1, "one approval")
        let approval = approvals[0]
        try require(approval.kind == .command && approval.command == "touch x" && approval.detail == "Create empty file x in current directory"
                    && approval.decisions == [.allowOnce, .allowForSession, .deny] && approval.toolCallID == "toolu_01RyooMhfnEFhVq86jGFWj45",
                    "shell approval \(approval)")
        try require(events.contains(.approvalResolved(id: approval.id)), "permission.completed resolves the approval")
        let reasoning = events.compactMap { if case .reasoning(_, let text) = $0 { text } else { nil } }
        try require(!reasoning.isEmpty, "reasoning deltas are reported")
        try require(mapper.model == CopilotModelState(choosing: CopilotModel(id: "claude-haiku-5.5")), "model \(mapper.model)")
        try require(!mapper.isInTurn, "idle after the last turn")
    }

    static func replaysHistoryFixture() throws {
        let history = try RuntimeJSON(data: Data(contentsOf: fixtures.appending(path: "history.json")))
        var mapper = CopilotRuntimeMapper()
        let events = (history["events"]?.array ?? []).flatMap { mapper.map($0, replaying: true) }
        for event in events {
            switch event {
            case .turnStarted, .turnEnded, .approvalRequested, .notice: throw NSError(domain: "replay must not emit \(event)", code: 1)
            default: break
            }
        }
        let users = events.compactMap { if case .userMessage(_, let text) = $0 { text } else { nil } }
        try require(users.count == 3, "replayed user messages \(users)")
        try require(lastText(events, id: "0eb7452f-a82c-43c1-9775-355202e2cc9a") == "ok", "replayed reply")
        try require(tools(events).last?.state == .completed, "replayed tool completed")
        try require(!mapper.isInTurn, "replay leaves no turn open")
    }

    static func event(_ type: String, _ data: RuntimeJSON) -> RuntimeJSON {
        ["type": .string(type), "id": .string(UUID().uuidString), "data": data]
    }

    static func mapsSyntheticEvents() throws {
        var mapper = CopilotRuntimeMapper()
        try require(mapper.map(event("session.error", ["message": "Rate limited"])) == [.notice("Rate limited")], "error outside a turn is a notice")
        _ = mapper.map(event("user.message", ["content": "go", "messageId": "u1", "interactionId": "i1"]))
        let question = mapper.map(event("user_input.requested", ["requestId": "q1", "question": "Which?", "choices": ["a", "b"]]))
        try require(question == [.approvalRequested(AgentApproval(id: "q1", kind: .question, title: "Which?", choices: ["a", "b"],
                                                                  allowsFreeform: false, decisions: [.cancel]))], "question \(question)")
        try require(mapper.map(event("user_input.completed", ["requestId": "q1", "answer": "a"])) == [.approvalResolved(id: "q1")], "answered")
        _ = mapper.map(event("tool.execution_start", ["toolCallId": "t1", "toolName": "bash", "arguments": ["command": "ls"]]))
        _ = mapper.map(event("tool.shell_output", ["toolCallId": "t1", "text": "a\n", "sequence": 0]))
        let output = mapper.map(event("tool.shell_output", ["toolCallId": "t1", "text": "b\n", "sequence": 1]))
        try require(tools(output).first?.output == "a\nb\n", "shell output accumulates")
        _ = mapper.map(event("tool.execution_start", ["toolCallId": "t2", "toolName": "view", "arguments": ["path": "/tmp/a"]]))
        let failed = mapper.map(event("tool.execution_complete", ["toolCallId": "t2", "success": false, "error": ["message": "No such file"]]))
        try require(tools(failed).first?.state == .failed && tools(failed).first?.output == "No such file", "failed tool")
        _ = mapper.map(event("assistant.message", ["messageId": "m1", "content": "All done"]))
        try require(mapper.map(event("tool.execution_start", ["toolCallId": "t3", "toolName": "task_complete", "arguments": ["summary": "All done"]])).isEmpty,
                    "task_complete repeating the reply is hidden")
        try require(mapper.map(event("tool.execution_complete", ["toolCallId": "t3", "success": true])).isEmpty, "task_complete is not a tool")
        _ = mapper.map(event("session.error", ["errorType": "quota", "message": "Out of requests"]))
        let ended = mapper.map(event("session.idle", [:]))
        try require(ended.last == .turnEnded(id: "i1", outcome: .failed, error: "Out of requests"), "error fails the turn \(ended)")
        try require(tools(ended).map(\.id) == ["t1"] && tools(ended).first?.state == .failed, "running tools close with the turn")
        try require(mapper.map(event("session.idle", [:])).isEmpty, "idle without a turn is ignored")
        try require(mapper.map(event("model.call_start", ["x": 1])).isEmpty && mapper.map(["data": [:]]).isEmpty, "unknown events are ignored")
        _ = mapper.map(event("assistant.turn_start", ["turnId": "0", "interactionId": "i2"]))
        try require(mapper.connectionClosed("boom") == [.turnEnded(id: "i2", outcome: .failed, error: "boom")], "closed connection fails the turn")
        let hooked = mapper.map(event("permission.requested", ["requestId": "p9", "resolvedByHook": true, "permissionRequest": ["kind": "shell"]]))
        try require(hooked.isEmpty, "hook-resolved permissions are not asked")
        let resumed = mapper.map(event("session.resume", ["alreadyInUse": true, "selectedModel": "gpt-6-luna"]))
        try require(resumed.count == 2, "in-use resume warns and reports the model")
        let automatic = mapper.map(event("session.model_change", ["newModel": "claude-sonnet-5.5", "source": "user"]))
        try require(automatic == [.options(AgentOptionsReport(copilot: CopilotModelState(choosing: CopilotModel(id: "claude-sonnet-5.5"))))], "model change")

        var tooling = CopilotRuntimeMapper()
        _ = tooling.map(event("user.message", ["content": "go", "messageId": "u2", "interactionId": "i3"]))
        let edit = tools(tooling.map(event("tool.execution_start", ["toolCallId": "e1", "toolName": "edit", "arguments": ["old_str": "a", "new_str": "b", "file": "/tmp/a.swift"]])))
        try require(edit.first?.summary == "/tmp/a.swift" && edit.first?.detail == nil, "running tools show a readable summary, not JSON: \(edit)")
        let bash = tools(tooling.map(event("tool.execution_start", ["toolCallId": "b1", "toolName": "bash", "arguments": ["command": "ls", "description": "List"]])))
        try require(bash.first?.summary == "ls" && bash.first?.detail == "List", "commands keep their description")
        let chunk = String(repeating: "x", count: 200_000)
        _ = tooling.map(event("tool.shell_output", ["toolCallId": "b1", "text": .string(chunk)]))
        let capped = tools(tooling.map(event("tool.shell_output", ["toolCallId": "b1", "text": .string(chunk)])))
        try require(capped.first?.output?.utf8.count == CopilotRuntimeMapper.outputLimit, "shell output is capped")
        _ = tooling.map(event("tool.execution_complete", ["toolCallId": "b1", "success": true, "result": ["content": "done"]]))
        let after = tooling.map(event("tool.shell_output", ["toolCallId": "b1", "text": "late"]))
        try require(after.isEmpty, "finished tools are pruned")
        let closed = tooling.map(event("session.idle", [:]))
        try require(tools(closed).map(\.id) == ["e1"], "only the unfinished tool closes with the turn")
    }

    static func encodesApprovals() throws {
        try require(CopilotRuntimeApprovals.permissionResult(for: .decision(.allowOnce)) == ["kind": "approve-once"], "once")
        try require(CopilotRuntimeApprovals.permissionResult(for: .decision(.allowForSession)) == ["kind": "approve-for-session"], "session")
        try require(CopilotRuntimeApprovals.permissionResult(for: .decision(.deny)) == ["kind": "reject"], "deny")
        try require(CopilotRuntimeApprovals.permissionResult(for: .decision(.cancel)) == ["kind": "reject"], "cancel")
        try require(CopilotRuntimeApprovals.permissionResult(for: .answer("use rg")) == ["kind": "reject", "feedback": "use rg"], "feedback")
        try require(CopilotRuntimeApprovals.userInputResponse(for: .answer("a"), choices: ["a"]) == ["answer": "a", "wasFreeform": false], "choice")
        try require(CopilotRuntimeApprovals.userInputResponse(for: .answer("z"), choices: ["a"]) == ["answer": "z", "wasFreeform": true], "freeform")
        let write = CopilotRuntimeApprovals.permission(from: ["requestId": "w1", "permissionRequest": [
            "kind": "write", "fileName": "/tmp/a.swift", "diff": "+x", "intention": "Edit a", "canOfferSessionApproval": false]])
        try require(write?.kind == .fileChange && write?.paths == ["/tmp/a.swift"] && write?.diff == "+x" && write?.decisions == [.allowOnce, .deny], "write \(String(describing: write))")
        let mcp = CopilotRuntimeApprovals.permission(from: ["requestId": "m1", "permissionRequest": [
            "kind": "mcp", "serverName": "github", "toolName": "create_issue", "toolTitle": "Create issue", "readOnly": false]])
        try require(mcp?.kind == .permission && mcp?.title.contains("Create issue") == true && mcp?.decisions.contains(.allowForSession) == true, "mcp")
        let url = CopilotRuntimeApprovals.permission(from: ["requestId": "u1", "permissionRequest": ["kind": "url", "url": "https://example.com", "intention": "Docs"]])
        try require(url?.detail == "https://example.com\nDocs", "url")
        try require(CopilotRuntimeApprovals.permission(from: ["requestId": "x"]) == nil, "malformed permission")
        let question = CopilotRuntimeApprovals.question(from: ["question": "Name?"], fallbackID: "input:7")
        try require(question?.id == "input:7" && question?.allowsFreeform == true, "question without requestId")
    }

    static func readsSessionLocks() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "heka-copilot-locks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = directory.appending(path: "s1")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        let me = ProcessInfo.processInfo.processIdentifier
        for name in ["inuse.\(me).lock", "inuse.\(me).hold", "inuse.999999.lock", "inuse.x.lock", "events.jsonl"] {
            FileManager.default.createFile(atPath: session.appending(path: name).path, contents: Data())
        }
        try require(CopilotRuntimeSessionLock.holders(of: "s1", in: directory) == [me], "live holders only")
        try require(CopilotRuntimeSessionLock.holders(of: "missing", in: directory).isEmpty, "missing session")
        try CopilotRuntimeSessionLock.ensureAvailable("s1", ownedBy: me, in: directory)
        do {
            try CopilotRuntimeSessionLock.ensureAvailable("s1", ownedBy: nil, in: directory)
            throw NSError(domain: "a session held by another process must be refused", code: 1)
        } catch let error as AgentRuntimeError {
            try require(error.localizedDescription.contains("\(me)"), "lock error names the process")
        }
    }

    static func fakeExecutable(named name: String) throws -> String {
        let directory = FileManager.default.temporaryDirectory.appending(path: "heka-copilot-fake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appending(path: name)
        try FileManager.default.copyItem(at: fixtures.appending(path: "fake-copilot.py"), to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        return target.path
    }

    static func record(_ runtime: CopilotRuntime) -> CopilotEventLog {
        let log = CopilotEventLog()
        Task {
            for await event in runtime.events { await log.add(event) }
            await log.end()
        }
        return log
    }

    static func wait(_ log: CopilotEventLog, from start: Int, _ description: String, _ predicate: (AgentRuntimeEvent) -> Bool) async throws -> [AgentRuntimeEvent] {
        for _ in 0..<200 {
            let events = Array(await log.events.dropFirst(start))
            if events.contains(where: predicate) { return events }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw NSError(domain: "timed out waiting for \(description): \(await log.events)", code: 1)
    }

    static func isTurnEnd(_ event: AgentRuntimeEvent) -> Bool {
        if case .turnEnded = event { true } else { false }
    }

    static func drivesFakeServer() async throws {
        let server = CopilotRuntimeServer(executableName: try fakeExecutable(named: "fake-copilot"))
        let runtime = CopilotRuntime(server: server)
        let terminal = await runtime.terminal()
        try require(terminal == nil && runtime.provider == .copilot, "no live attach")
        try require(runtime.capabilities.contains([.steer, .sessionApproval, .questions]) && !runtime.capabilities.contains(.liveAttach), "capabilities")
        let log = record(runtime)
        let directory = FileManager.default.temporaryDirectory.path
        do { try await runtime.send("x"); throw NSError(domain: "send before start", code: 1) } catch AgentRuntimeError.notStarted {}
        let id = try await runtime.start(AgentRuntimeStart(directory: directory, model: "claude-haiku-5.5"))
        try require(id == "s1", "session id")
        var events = try await wait(log, from: 0, "backlogged session.start") { if case .options = $0 { true } else { false } }
        try require(events.first == .sessionStarted(id: "s1"), "sessionStarted first \(events)")

        var mark = await log.count()
        try await runtime.send("hi")
        events = try await wait(log, from: mark, "first turn", isTurnEnd)
        try require(events == [.turnStarted(id: "i-hi"), .userMessage(id: "u-hi", text: "hi"), .assistantText(id: events[2].replyID ?? "", text: "echo:hi"),
                               .turnEnded(id: "i-hi", outcome: .completed, error: nil)], "plain turn \(events)")

        mark = await log.count()
        try await runtime.send("ask")
        events = try await wait(log, from: mark, "question") { if case .approvalRequested = $0 { true } else { false } }
        guard case .approvalRequested(let question)? = events.last else { throw NSError(domain: "question event", code: 1) }
        try require(question.id == "q1" && question.kind == .question && question.choices == ["red", "blue"], "question \(question)")
        try await runtime.respond(to: "q1", with: .answer("blue"))
        events = try await wait(log, from: mark, "answered turn", isTurnEnd)
        try require(events.filter { $0 == .approvalResolved(id: "q1") }.count == 1, "question resolves once \(events)")
        try require(events.contains { $0.replyText == "answer:blue" }, "answer reached the server \(events)")

        mark = await log.count()
        try await runtime.send("perm")
        events = try await wait(log, from: mark, "permission") { if case .approvalRequested = $0 { true } else { false } }
        try await runtime.respond(to: "p1", with: .decision(.allowOnce))
        do { try await runtime.respond(to: "p1", with: .decision(.deny)); throw NSError(domain: "second answer accepted", code: 1) }
        catch AgentRuntimeError.unknownApproval {}
        events = try await wait(log, from: mark, "permission turn", isTurnEnd)
        try require(events.filter { $0 == .approvalResolved(id: "p1") }.count == 1, "permission resolves once \(events)")
        try require(tools(events).last?.state == .completed && tools(events).last?.output == "ok", "tool completes \(tools(events))")
        try require(events.contains { $0.replyText == "perm:approve-once" }, "decision encoding reached the server")

        mark = await log.count()
        try await runtime.send("slow")
        _ = try await wait(log, from: mark, "slow start") { $0.replyText == "Once" }
        try await runtime.send("more")
        events = try await wait(log, from: mark, "steered turn", isTurnEnd)
        try require(events.contains { $0.replyText == "echo:more:immediate" }, "sending during a turn steers \(events)")

        mark = await log.count()
        try await runtime.send("slow")
        _ = try await wait(log, from: mark, "slow again") { $0.replyText == "Once" }
        try await runtime.interrupt()
        events = try await wait(log, from: mark, "interrupted turn", isTurnEnd)
        try require(events.last == .turnEnded(id: "i-slow", outcome: .interrupted, error: nil), "interrupt \(events)")

        await runtime.stop()
        events = try await wait(log, from: mark, "exit on stop") { if case .exited = $0 { true } else { false } }
        try require(events.last == .exited(error: nil), "stop exits cleanly \(events)")

        let trusting = CopilotRuntime(server: server)
        let trustingLog = record(trusting)
        _ = try await trusting.start(AgentRuntimeStart(directory: directory, skipsPermissions: true))
        try await trusting.send("perm")
        events = try await wait(trustingLog, from: 0, "approved turn", isTurnEnd)
        try require(!events.contains { if case .approvalRequested = $0 { true } else { false } }, "skipping permissions asks nothing \(events)")
        try require(events.contains { $0.replyText == "perm:approve-for-session" }, "permissions are approved for the session")
        await trusting.stop()

        let resumed = CopilotRuntime(server: server)
        let resumedLog = record(resumed)
        let resumedID = try await resumed.start(AgentRuntimeStart(directory: directory, resume: "s1"))
        try require(resumedID == "s1", "resume id")
        events = try await wait(resumedLog, from: 0, "resume model") { if case .options = $0 { true } else { false } }
        try require(Array(events.prefix(2)) == [.sessionStarted(id: "s1"), .history([.userMessage(id: "hu", text: "earlier"), .assistantText(id: "hm", text: "before")])],
                    "history replays before live events \(events)")
        try require(!events.contains { if case .turnStarted = $0 { true } else { false } }, "replay opens no turn")

        let stopped = CopilotRuntime(server: server)
        await stopped.stop()
        do {
            _ = try await stopped.start(AgentRuntimeStart(directory: directory))
            throw NSError(domain: "a stopped runtime started", code: 1)
        } catch AgentRuntimeError.exited {}

        await server.shutdown()
        events = try await wait(resumedLog, from: 0, "exit on shutdown") { if case .exited = $0 { true } else { false } }
        try require(events.last == .exited(error: "GitHub Copilot stopped."), "server loss exits the runtime \(events)")
        var ended = false
        for _ in 0..<100 where !ended {
            ended = await resumedLog.ended
            if !ended { try await Task.sleep(for: .milliseconds(20)) }
        }
        try require(ended, "event stream finishes")
    }

    static func latestOptions(_ events: [AgentRuntimeEvent]) -> NativeAgentOptions? {
        events.reversed().lazy.compactMap { event -> NativeAgentOptions? in
            if case .nativeOptions(let options) = event { options } else { nil }
        }.first
    }

    static func switchesModes() async throws {
        try require(CopilotRuntimeOptions.modes.map(\.id) == ["interactive", "plan", "autopilot"]
                    && CopilotRuntimeOptions.modes.allSatisfy { !$0.systemImage.isEmpty && !$0.summary.isEmpty }, "Copilot offers three modes with an icon and a summary")
        let server = CopilotRuntimeServer(executableName: try fakeExecutable(named: "fake-copilot"))
        let runtime = CopilotRuntime(server: server)
        let log = record(runtime)
        let directory = FileManager.default.temporaryDirectory.appending(path: "heka-options").path
        _ = try await runtime.start(AgentRuntimeStart(directory: directory, mode: "plan"))
        var events = try await wait(log, from: 0, "options in plan mode") { if case .nativeOptions(let found) = $0 { found.mode == "plan" && !found.models.isEmpty } else { false } }
        var options = latestOptions(events)
        try require(options?.modes.map(\.id) == ["interactive", "plan", "autopilot"], "the modes are reported \(String(describing: options))")
        var mark = await log.count()
        try await runtime.setMode("autopilot")
        events = try await wait(log, from: mark, "autopilot") { if case .nativeOptions(let found) = $0 { found.mode == "autopilot" } else { false } }
        options = latestOptions(events)
        try require(options?.model == "auto" && options?.mode == "autopilot", "the mode switch keeps the model \(String(describing: options))")
        mark = await log.count()
        try await runtime.setMode("interactive")
        _ = try await wait(log, from: mark, "interactive") { if case .nativeOptions(let found) = $0 { found.mode == "interactive" } else { false } }
        do {
            try await runtime.setMode("bogus")
            throw NSError(domain: "An unknown mode was accepted", code: 1)
        } catch AgentRuntimeError.unknownMode(let mode) {
            try require(mode == "bogus", "the unlisted mode is named")
        }
        await runtime.stop()
        await server.shutdown()
        print("PASS Copilot runtime modes")
    }

    static func reportsAndSwitchesOptions() async throws {
        let mapped = CopilotRuntimeOptions.outcome(of: ["kind": "agent-prompt", "prompt": "do it"])
        try require(mapped == .prompt("do it") && CopilotRuntimeOptions.outcome(of: ["kind": "select-subcommand"]) == .unsupported, "command outcomes")
        let server = CopilotRuntimeServer(executableName: try fakeExecutable(named: "fake-copilot"))
        let runtime = CopilotRuntime(server: server)
        let log = record(runtime)
        let directory = FileManager.default.temporaryDirectory.appending(path: "heka-options").path
        _ = try await runtime.start(AgentRuntimeStart(directory: directory, effort: "high"))
        var events = try await wait(log, from: 0, "native options") { if case .nativeOptions = $0 { true } else { false } }
        var options = latestOptions(events)
        try require(options?.models.map(\.id) == ["auto", "claude-sonnet-5.5", "gpt-6-luna"], "enabled models are listed \(String(describing: options))")
        try require(options?.models[2].efforts == ["none", "medium"] && options?.models[1].defaultEffort == "low", "efforts come from the model capabilities")
        try require(options?.model == "auto" && options?.effort == "high" && options?.currentModel?.isDefault == true, "auto is the current model and the launch effort applies")
        try require(options?.commands.map(\.name) == ["compact", "usage", "dialog", "agent", "model", "tasks", "instructions", "lsp", "permissions"]
                    && options?.commands.first?.argument == "focus",
                    "Copilot commands are listed without experimental ones, then the panel-only commands \(String(describing: options?.commands.map(\.name)))")
        try require(options?.commands.filter(\.opensPanel).map(\.name) == ["usage", "agent", "model", "tasks", "instructions", "lsp", "permissions"],
                    "panel commands are marked")

        var mark = await log.count()
        try await runtime.setOptions(model: "claude-sonnet-5.5", effort: "low")
        events = try await wait(log, from: mark, "switched model") { if case .nativeOptions(let found) = $0 { found.model == "claude-sonnet-5.5" } else { false } }
        options = latestOptions(events)
        try require(options?.effort == "low", "the effort travels with the model switch")
        mark = await log.count()
        try await runtime.setOptions(model: nil, effort: "high")
        events = try await wait(log, from: mark, "effort change") { if case .nativeOptions(let found) = $0 { found.effort == "high" } else { false } }
        try require(latestOptions(events)?.model == "claude-sonnet-5.5", "changing the effort keeps the model")

        mark = await log.count()
        try await runtime.send("/usage")
        _ = try await wait(log, from: mark, "text command") { $0 == .commandResult(command: "usage", text: "usage: 3 requests") }
        _ = try await wait(log, from: mark, "a command without a turn settles the session") { $0 == .idle }
        mark = await log.count()
        try await runtime.send("/compact now")
        events = try await wait(log, from: mark, "prompt command", isTurnEnd)
        try require(events.contains { $0.replyText == "echo:compact:now" }, "a prompt command sends its prompt \(events)")
        mark = await log.count()
        try await runtime.send("/dialog")
        events = try await wait(log, from: mark, "dialog command") { if case .notice = $0 { true } else { false } }
        try require(!events.contains { if case .turnStarted = $0 { true } else { false } }, "a dialog command sends nothing")
        await runtime.stop()
        await server.shutdown()
        print("PASS Copilot runtime options and commands")
    }

    static func panelFixture() throws -> RuntimeJSON {
        try RuntimeJSON(data: Data(contentsOf: fixtures.appending(path: "panels.json")))
    }

    static func item(_ panel: AgentPanel, _ id: String) -> AgentPanel.Item? {
        panel.sections.flatMap(\.items).first { $0.id == id }
    }

    static func mapsPanelFixtures() throws {
        let fixture = try panelFixture()
        let skills = CopilotRuntimePanels.skills(fixture["skills.list"] ?? .null, state: CopilotRuntimePanelState())
        try require(skills.id == "skills" && skills.isSearchable && skills.actions.map(\.id) == ["add", "reload"], "skills panel \(skills)")
        try require(skills.sections.map(\.id) == ["project", "builtin"], "skills are grouped by source \(skills.sections.map(\.id))")
        let hello = item(skills, "skill:hello-panel")
        try require(hello?.state == .on && hello?.primaryAction == "disable" && hello?.badges == ["project", "/hello-panel"]
                    && hello?.actions.map(\.id) == ["use"] && hello?.detail == "/tmp/project/.github/skills/hello-panel/SKILL.md", "project skill \(String(describing: hello))")
        let builtin = item(skills, "skill:pr-stack")
        try require(builtin?.actions.isEmpty == true && builtin?.badges == ["builtin"], "a skill the user cannot invoke has no Use action")

        var state = CopilotRuntimePanelState()
        state.tools["panel-test"] = fixture["mcp.listTools"]?["tools"]?.array ?? []
        let mcp = CopilotRuntimePanels.mcp(configured: fixture["mcp.listConfigured"] ?? .null, live: fixture["mcp.list"], state: state)
        try require(mcp.sections.first?.items.map(\.id) == ["server:github-mcp-server", "server:panel-test"], "mcp servers \(mcp)")
        let github = item(mcp, "server:github-mcp-server")
        try require(github?.title == "GitHub MCP Server" && github?.subtitle == "Connected" && github?.state == .on
                    && github?.actions.map(\.id) == ["restart", "tools"] && github?.detail == nil, "live status wins over the configured snapshot")
        try require(item(mcp, "server:panel-test")?.detail == "echo — Echo text back", "revealed tools \(String(describing: item(mcp, "server:panel-test")))")

        let plugins = CopilotRuntimePanels.plugins(fixture["plugins.list"] ?? .null, marketplaces: fixture["plugins.marketplaces.list"] ?? .null, state: CopilotRuntimePanelState())
        try require(plugins.message == "No plugins installed." && plugins.sections.map(\.id) == ["marketplaces"], "empty plugin panel \(plugins)")
        let market = item(plugins, "marketplace:awesome-copilot")
        try require(market?.actions.map(\.id) == ["browse"] && market?.badges == ["default"], "the default marketplace cannot be removed")

        let usage = CopilotRuntimePanels.usage(fixture["usage.getMetrics"] ?? .null, quota: fixture["quota.get"])
        try require(usage.sections.map(\.id) == ["session", "quota"] && item(usage, "quota:premium_interactions")?.subtitle == "0 of 30000 used · 100% left"
                    && usage.sections.last?.footer == "Plan: business", "usage panel \(usage)")
        let permissions = CopilotRuntimePanels.permissions(mode: fixture["permissions.getMode"] ?? .null, allowAll: fixture["permissions.getAllowAll"],
                                                           paths: fixture["permissions.paths.list"])
        try require(item(permissions, "mode")?.subtitle == "Manual approval" && item(permissions, "allow-all")?.subtitle == "Off"
                    && item(permissions, "directory:/tmp/project")?.badges == ["primary"] && permissions.actions.map(\.id) == ["reset"]
                    && permissions.actions.first?.confirmation != nil && permissions.sections.allSatisfy { $0.items.allSatisfy { $0.primaryAction == nil } },
                    "permissions are read-only apart from revoking approvals \(permissions)")
        let lsp = CopilotRuntimePanels.languageServers(fixture["lsp.list"] ?? .null)
        try require(lsp.message == "No language servers configured." && lsp.sections.first?.footer == "/Users/me/.copilot/lsp-config.json", "empty lsp panel")
        try require(CopilotRuntimePanels.agents(fixture["agent.list"] ?? .null, current: fixture["agent.getCurrent"] ?? .null).sections.first?.items.map(\.state) == [.selected],
                    "the default agent is selected without custom agents")
        let chronicle = CopilotRuntimePanels.subcommands(fixture["chronicle"] ?? .null, panelID: "chronicle", state: CopilotRuntimePanelState())
        try require(chronicle.title == "Chronicle" && chronicle.sections.map(\.title) == ["Insights", "Utilities"]
                    && item(chronicle, "option:reindex")?.primaryAction == "run" && item(chronicle, "option:search")?.actions.first?.input != nil,
                    "subcommands become a panel \(chronicle)")
        try require(CopilotRuntimePanels.tasks(fixture["tasks.list"] ?? .null, schedules: fixture["schedule.list"]).message == "No background tasks or scheduled prompts.",
                    "empty tasks panel")
        try require(CopilotRuntimePanels.instructions(fixture["instructions.getSources"] ?? .null).sections.isEmpty, "no instructions")
    }

    static func mapsSyntheticPanels() throws {
        var state = CopilotRuntimePanelState()
        state.marketplace = "market"
        state.marketplacePlugins = [["name": "lint", "description": "Lint code"], ["name": "fmt"]]
        let plugins = CopilotRuntimePanels.plugins(["plugins": [["name": "fmt", "marketplace": "market", "version": "1.2", "enabled": false],
                                                                ["name": "corp", "marketplace": "corp", "enabled": true, "managed": true]]],
                                                   marketplaces: ["marketplaces": [["name": "market", "source": "GitHub: o/r"]]], state: state)
        try require(plugins.sections.map(\.id) == ["installed", "browse", "marketplaces"] && plugins.actions.first?.id == "stop-browsing", "plugin sections \(plugins)")
        let fmt = item(plugins, "plugin:fmt")
        try require(fmt?.state == .off && fmt?.primaryAction == "enable" && fmt?.subtitle == "v1.2" && fmt?.actions.map(\.id) == ["update", "uninstall"]
                    && fmt?.actions.last?.role == .destructive && fmt?.actions.last?.confirmation != nil, "installed plugin \(String(describing: fmt))")
        try require(item(plugins, "plugin:corp")?.primaryAction == nil && item(plugins, "plugin:corp")?.actions.isEmpty == true, "managed plugins are locked")
        try require(item(plugins, "available:lint@market")?.actions.map(\.id) == ["install"] && item(plugins, "available:fmt@market")?.badges == ["installed"],
                    "browsed plugins")
        try require(item(plugins, "marketplace:market")?.actions.map(\.id) == ["browse", "remove"], "a registered marketplace can be removed")

        let tasks = CopilotRuntimePanels.tasks(["tasks": [
            ["type": "agent", "id": "t1", "description": "Explore", "status": "running", "agentType": "explore", "prompt": "look around"],
            ["type": "shell", "id": "t2", "description": "Server", "status": "completed", "command": "npm start"],
        ]], schedules: ["entries": [["id": 3, "prompt": "check ci", "recurring": true, "nextRunAt": "soon"]]])
        try require(item(tasks, "task:t1")?.state == .running && item(tasks, "task:t1")?.actions.map(\.id) == ["cancel"]
                    && item(tasks, "task:t1")?.subtitle == "explore · running", "running task \(tasks)")
        try require(item(tasks, "task:t2")?.actions.map(\.id) == ["remove"] && item(tasks, "task:t2")?.detail == "npm start", "finished shell task")
        try require(item(tasks, "schedule:3")?.actions.map(\.id) == ["stop"] && item(tasks, "schedule:3")?.title == "check ci", "scheduled prompt")

        let agents = CopilotRuntimePanels.agents(["agents": [["name": "rev", "displayName": "Reviewer", "description": "Reviews", "id": "rev", "source": "user"]]],
                                                 current: ["agent": ["name": "rev", "displayName": "Reviewer", "description": "", "id": "rev"]])
        try require(agents.sections.first?.items.map(\.state) == [.unselected, .selected] && agents.message == nil, "selected agent \(agents)")

        let models = CopilotRuntimePanels.model(NativeAgentOptions(models: [NativeAgentModel(id: "auto", name: "Auto", isDefault: true),
                                                                            NativeAgentModel(id: "gpt", name: "GPT", efforts: ["low", "high"], defaultEffort: "low")],
                                                                   model: "gpt"))
        try require(models.sections.map(\.id) == ["models", "efforts"] && item(models, "model:gpt")?.state == .selected
                    && item(models, "effort:low")?.state == .selected && item(models, "effort:high")?.state == .unselected, "model panel \(models)")

        let parameters = CopilotRuntimePanels.contextParameters(model: "gpt", in: ["models": [["id": "gpt", "capabilities": ["limits": ["max_prompt_tokens": 900, "max_output_tokens": 100]]]]])
        try require(parameters == ["promptTokenLimit": 900, "outputTokenLimit": 100, "selectedModel": "gpt"], "context parameters \(String(describing: parameters))")
        try require(CopilotRuntimePanels.contextParameters(model: "auto", in: ["models": [["id": "auto", "capabilities": [:]]]]) == nil, "auto has no limits")
        let context = CopilotRuntimePanels.context(["contextInfo": ["modelName": "gpt", "systemTokens": 100, "conversationTokens": 50, "toolDefinitionsTokens": 40,
                                                                    "mcpToolsTokens": 10, "totalTokens": 200, "promptTokenLimit": 900, "compactionThreshold": 720,
                                                                    "limit": 800, "bufferTokens": 0]], fallback: nil)
        try require(context.message == "gpt · 200 of 800 tokens (25%)" && item(context, "system")?.subtitle == "100 of 800 tokens (13%)", "context panel \(context)")
        let pending = CopilotRuntimePanels.context(nil, fallback: "Send a message first")
        try require(pending.message == "Send a message first" && pending.isMonospaced && pending.sections.isEmpty, "context fallback")

        let lsp = CopilotRuntimePanels.languageServers(["configs": [["id": "sourcekit", "fileExtensions": [".swift": "swift"], "disabled": true]], "warnings": ["bad"]])
        try require(item(lsp, "lsp:sourcekit")?.state == .off && item(lsp, "lsp:sourcekit")?.primaryAction == "enable" && lsp.sections.first?.footer == "bad", "lsp \(lsp)")
        let instructions = CopilotRuntimePanels.instructions(["sources": [["id": "repo", "label": "AGENTS.md", "sourcePath": "/r/AGENTS.md", "content": "Be nice",
                                                                           "type": "repo", "location": "repository", "applyTo": ["*.swift"]]]])
        try require(item(instructions, "instruction:repo")?.detail == "Be nice" && item(instructions, "instruction:repo")?.badges == ["repository", "repo", "*.swift"],
                    "instructions \(instructions)")
        let session = CopilotRuntimePanels.session(id: "s1", directory: "/r", name: ["name": "Work"], plan: ["exists": true, "content": "1. do", "path": "/p"])
        try require(item(session, "name")?.subtitle == "Work" && item(session, "name")?.actions.first?.input?.initial == "Work" && item(session, "plan")?.detail == "1. do",
                    "session \(session)")

        try require(CopilotRuntimePanels.readable("Request session.mcp.listTools failed with message: not connected") == "not connected", "readable errors")
        try require(CopilotRuntimePanels.notice(from: ["warnings": ["w1"], "errors": ["e1"]]) == "w1\ne1" && CopilotRuntimePanels.notice(from: .null) == nil,
                    "diagnostics notice")
        try require(CopilotRuntimePanels.notice(from: ["removed": false, "dependentPlugins": ["a"]])?.contains("a") == true, "marketplace removal refusal")
    }

    static func plansPanelRequests() throws {
        func plan(_ panel: String, _ item: String?, _ action: String, _ input: String? = nil) throws -> CopilotRuntimePanelStep {
            try CopilotRuntimePanelStep.plan(AgentPanelRequest(panelID: panel, itemID: item, actionID: action, input: input))
        }
        let cases: [(CopilotRuntimePanelStep, CopilotRuntimePanelStep)] = [
            (try plan("skills", "skill:a:b", "disable"), .call("session.skills.disable", ["name": "a:b"])),
            (try plan("skills", "skill:hello", "use"), .prompt("/hello")),
            (try plan("skills", nil, "add", " ./x "), .invoke("skills", "add ./x")),
            (try plan("mcp", "server:files", "enable"), .call("session.mcp.enable", ["serverName": "files"])),
            (try plan("mcp", "server:files", "restart"), .call("session.mcp.restartServer", ["serverName": "files"])),
            (try plan("mcp", "server:files", "tools"), .showTools("files")),
            (try plan("plugin", "plugin:fmt", "disable"), .call("session.plugins.disable", ["names": ["fmt"]])),
            (try plan("plugin", "plugin:fmt", "uninstall"), .call("session.plugins.uninstall", ["name": "fmt"])),
            (try plan("plugin", "available:lint@market", "install"), .call("session.plugins.install", ["source": "lint@market"])),
            (try plan("plugin", nil, "install", "x@y"), .call("session.plugins.install", ["source": "x@y"])),
            (try plan("plugin", "marketplace:market", "browse"), .browse("market")),
            (try plan("plugin", nil, "stop-browsing"), .browse(nil)),
            (try plan("plugin", "marketplace:market", "remove"), .call("session.plugins.marketplaces.remove", ["name": "market"])),
            (try plan("agent", "agent:rev", "select"), .call("session.agent.select", ["name": "rev"])),
            (try plan("agent", "default", "deselect"), .call("session.agent.deselect", [:])),
            (try plan("model", "model:gpt", "select"), .selectModel("gpt")),
            (try plan("model", "effort:high", "select"), .selectEffort("high")),
            (try plan("tasks", "task:t1", "cancel"), .call("session.tasks.cancel", ["id": "t1"])),
            (try plan("tasks", "schedule:3", "stop"), .call("session.schedule.stop", ["id": 3])),
            (try plan("lsp", "lsp:sourcekit", "disable"), .call("session.lsp.set", ["serverId": "sourcekit", "enabled": false])),
            (try plan("session", "name", "rename", "New"), .call("session.name.set", ["name": "New"])),
            (try plan("permissions", nil, "reset"), .call("session.permissions.resetSessionApprovals", ["includeLocation": true])),
            (try plan("chronicle", "option:search", "run-with", "flaky"), .invoke("chronicle", "search flaky")),
            (try plan("usage", nil, "refresh"), .refresh),
        ]
        for (index, (found, expected)) in cases.enumerated() {
            try require(found == expected, "request \(index) plans \(found) instead of \(expected)")
        }
        let selecting = try plan("agent", "agent:rev", "select")
        let showing = try plan("mcp", "server:files", "tools")
        try require(selecting.changesOptions && !showing.changesOptions, "option refresh")
        for (panel, item, action, input) in [("session", "name", "rename", "  "), ("permissions", nil, "allow-all", nil), ("nope", nil, "refresh", nil),
                                             ("skills", "server:x", "enable", nil)] as [(String, String?, String, String?)] {
            do {
                _ = try plan(panel, item, action, input)
                throw NSError(domain: "\(panel) \(action) was accepted", code: 1)
            } catch AgentRuntimeError.protocolError {}
        }
        try require(CopilotRuntimePanelKind(RuntimeSlashInvocation("/skills reload")!) == nil && CopilotRuntimePanelKind(RuntimeSlashInvocation("/permissions allow-all")!) == .permissions
                    && CopilotRuntimePanelKind(RuntimeSlashInvocation("/models")!) == .model && CopilotRuntimePanelKind(RuntimeSlashInvocation("/compact")!) == nil,
                    "panel commands open without arguments, and permission changes never reach Copilot")
    }

    static func drivesPanels() async throws {
        let server = CopilotRuntimeServer(executableName: try fakeExecutable(named: "fake-copilot"))
        let runtime = CopilotRuntime(server: server)
        let log = record(runtime)
        do { _ = try await runtime.openPanel(RuntimeSlashInvocation("/skills")!); throw NSError(domain: "panel before start", code: 1) }
        catch AgentRuntimeError.notStarted {}
        _ = try await runtime.start(AgentRuntimeStart(directory: FileManager.default.temporaryDirectory.appending(path: "heka-options").path))
        _ = try await wait(log, from: 0, "native options") { if case .nativeOptions = $0 { true } else { false } }
        let none = try await runtime.openPanel(RuntimeSlashInvocation("/compact")!)
        try require(none == nil, "a plain command opens no panel")

        guard let skills = try await runtime.openPanel(RuntimeSlashInvocation("/skills")!) else { throw NSError(domain: "skills panel", code: 1) }
        try require(item(skills, "skill:hello")?.state == .on, "skills panel opens \(skills)")
        var outcome = try await runtime.performPanel(AgentPanelRequest(panelID: "skills", itemID: "skill:hello", actionID: "disable"))
        guard case .panel(let disabled) = outcome else { throw NSError(domain: "toggle outcome \(outcome)", code: 1) }
        try require(item(disabled, "skill:hello")?.state == .off && item(disabled, "skill:hello")?.primaryAction == "enable", "the refreshed panel shows the toggle")
        do {
            _ = try await runtime.performPanel(AgentPanelRequest(panelID: "skills", itemID: "skill:ghost", actionID: "enable"))
            throw NSError(domain: "unknown skill accepted", code: 1)
        } catch AgentRuntimeError.protocolError(let message) {
            try require(message == "Unknown skill ghost", "server errors are readable \(message)")
        }
        outcome = try await runtime.performPanel(AgentPanelRequest(panelID: "skills", itemID: "skill:hello", actionID: "enable"))
        guard case .panel(let enabled) = outcome, item(enabled, "skill:hello")?.state == .on else { throw NSError(domain: "re-enable \(outcome)", code: 1) }
        outcome = try await runtime.performPanel(AgentPanelRequest(panelID: "skills", itemID: "skill:hello", actionID: "use"))
        try require(outcome == .prompt("/hello"), "using a skill sends its command \(outcome)")
        do {
            _ = try await runtime.performPanel(AgentPanelRequest(panelID: "skills", itemID: "skill:hello", actionID: "use"))
            throw NSError(domain: "a closed panel accepted an action", code: 1)
        } catch AgentRuntimeError.protocolError {}

        _ = try await runtime.openPanel(RuntimeSlashInvocation("/mcp")!)
        outcome = try await runtime.performPanel(AgentPanelRequest(panelID: "mcp", itemID: "server:files", actionID: "tools"))
        guard case .panel(let mcp) = outcome else { throw NSError(domain: "mcp outcome", code: 1) }
        try require(item(mcp, "server:files")?.detail == "read — Read a file" && item(mcp, "server:files")?.subtitle == "Connected", "mcp tools \(mcp)")

        _ = try await runtime.openPanel(RuntimeSlashInvocation("/agent")!)
        outcome = try await runtime.performPanel(AgentPanelRequest(panelID: "agent", itemID: "agent:reviewer", actionID: "select"))
        guard case .panel(let agents) = outcome else { throw NSError(domain: "agent outcome", code: 1) }
        try require(item(agents, "agent:reviewer")?.state == .selected && item(agents, "default")?.state == .unselected, "agent selection \(agents)")

        guard let chronicle = try await runtime.openPanel(RuntimeSlashInvocation("/chronicle")!) else { throw NSError(domain: "chronicle", code: 1) }
        try require(item(chronicle, "option:reindex") != nil, "select-subcommand opens a panel")
        outcome = try await runtime.performPanel(AgentPanelRequest(panelID: "chronicle", itemID: "option:reindex", actionID: "run"))
        guard case .panel(let ran) = outcome else { throw NSError(domain: "chronicle outcome", code: 1) }
        try require(ran.message == "ran reindex" && item(ran, "option:reindex") != nil, "a subcommand's text stays in the panel \(ran)")

        let mark = await log.count()
        try await runtime.send("/agent")
        let events = try await wait(log, from: mark, "panel-only command notice") { if case .notice = $0 { true } else { false } }
        try require(!events.contains { if case .turnStarted = $0 { true } else { false } }, "a panel-only command sent as text starts no turn")
        await runtime.stop()
        await server.shutdown()
        print("PASS Copilot runtime panels")
    }

    static func refusesOtherProtocols() async throws {
        let old = CopilotRuntime(server: CopilotRuntimeServer(executableName: try fakeExecutable(named: "fake-copilot-v3")))
        do {
            _ = try await old.start(AgentRuntimeStart(directory: "/tmp"))
            throw NSError(domain: "protocol 3 accepted", code: 1)
        } catch AgentRuntimeError.unsupportedVersion(let detail) {
            try require(detail.contains("9.9.9-fake") && detail.contains("3"), "version detail \(detail)")
        }
        let signedOut = CopilotRuntime(server: CopilotRuntimeServer(executableName: try fakeExecutable(named: "fake-copilot-signed-out")))
        do {
            _ = try await signedOut.start(AgentRuntimeStart(directory: "/tmp"))
            throw NSError(domain: "signed-out server accepted", code: 1)
        } catch AgentRuntimeError.protocolError(let message) {
            try require(message.contains("copilot login"), "login hint \(message)")
        }
    }
}

extension AgentRuntimeEvent {
    var replyText: String? {
        if case .assistantText(_, let text) = self { text } else { nil }
    }

    var replyID: String? {
        if case .assistantText(let id, _) = self { id } else { nil }
    }
}

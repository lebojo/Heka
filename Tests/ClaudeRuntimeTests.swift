import Foundation

@main struct ClaudeRuntimeTests {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: message, code: 1) }
    }

    static func lines(_ name: String) throws -> [RuntimeJSON] {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/\(name).jsonl"))
        return try data.split(separator: 0x0A).map { try RuntimeJSON(data: Data($0)) }
    }

    static func run(_ name: String, interruptAfterStart: Bool = false) throws -> (mapper: ClaudeRuntimeMapper, outputs: [ClaudeRuntimeOutput]) {
        var mapper = ClaudeRuntimeMapper()
        var outputs = mapper.beginTurn().map(ClaudeRuntimeOutput.event)
        if interruptAfterStart { mapper.requestInterrupt() }
        for line in try lines(name) { outputs += mapper.consume(line) }
        return (mapper, outputs)
    }

    static func events(_ outputs: [ClaudeRuntimeOutput]) -> [AgentRuntimeEvent] {
        outputs.compactMap { if case .event(let event) = $0 { event } else { nil } }
    }

    static func approvals(_ events: [AgentRuntimeEvent]) -> [AgentApproval] {
        events.compactMap { if case .approvalRequested(let approval) = $0 { approval } else { nil } }
    }

    static func outcomes(_ events: [AgentRuntimeEvent]) -> [AgentTurnOutcome] {
        events.compactMap { if case .turnEnded(_, let outcome, _) = $0 { outcome } else { nil } }
    }

    static func tools(_ events: [AgentRuntimeEvent]) -> [AgentRuntimeTool] {
        events.compactMap { if case .tool(let tool) = $0 { tool } else { nil } }
    }

    static func texts(_ events: [AgentRuntimeEvent]) -> [(id: String, text: String)] {
        events.compactMap { if case .assistantText(let id, let text) = $0 { (id, text) } else { nil } }
    }

    static func main() async throws {
        try allowedTurn()
        try deniedTurn()
        try question()
        try interrupts()
        try queuedTurns()
        try history()
        try encoding()
        try lifecycle()
        try sessionIdentity()
        try await stopBeforeStart()
        try optionsMapping()
        try await reportsAndSwitchesOptions()
        try panelMapping()
        try panelRequests()
        try await panelsThroughRuntime()
    }

    static func allowedTurn() throws {
        var (mapper, outputs) = try run("allow")
        let events = events(outputs)
        try require(outputs.contains { if case .controlResponse("req_1", nil, _) = $0 { true } else { false } }, "Initialize response is reported")
        try require(mapper.sessionID == "c687312b-35f1-4dbf-803d-56389e877cbb", "Session ID comes from system/init")
        try require(events.contains(.options(AgentOptionsReport(model: .haiku))), "Model is reported")
        let approval = try approvals(events).first ?? { throw NSError(domain: "No approval", code: 1) }()
        try require(approval.kind == .command && approval.command == "touch x", "Bash approval carries the command")
        try require(approval.decisions == [.allowOnce, .allowForSession, .deny, .cancel], "Suggestions allow a session rule")
        try require(approval.paths == ["/tmp/heka-fixture/x"] && approval.toolCallID == "toolu_01LKnxAtBApat2QYuCpc8p1j", "Blocked path and tool call are kept")
        let final = tools(events).last
        try require(final?.state == .completed && final?.summary == "touch x" && final?.output == "(Bash completed with no output)", "Tool completes with its output")
        try require(Set(tools(events).map(\.id)).count == 1, "Tool updates share one ID")
        try require(texts(events).last?.text == "done", "Final text is reported")
        try require(outcomes(events) == [.completed] && !mapper.isTurnRunning, "Result ends the turn as completed")
        try require(events.contains(.approvalResolved(id: approval.id)), "Turn end resolves an approval the CLI no longer waits for")
        try require((try? mapper.respond(to: approval.id, with: .decision(.allowOnce))) == nil, "Resolved approval cannot be answered")
        print("PASS Claude runtime allowed turn")
    }

    static func deniedTurn() throws {
        let events = events(try run("deny").outputs)
        try require(tools(events).last?.state == .failed && tools(events).last?.output == "The user denied this.", "Denied tool fails")
        try require(texts(events).last?.text == "refused" && outcomes(events) == [.completed], "Turn completes after a denial")
        print("PASS Claude runtime denied turn")
    }

    static func question() throws {
        let outputs = try run("question").outputs
        let events = events(outputs)
        let approval = try approvals(events).first ?? { throw NSError(domain: "No question", code: 1) }()
        try require(approval.kind == .question && approval.title == "Do you prefer red or blue?", "AskUserQuestion becomes a question")
        try require(approval.choices == ["Red", "Blue"] && approval.allowsFreeform && approval.decisions == [.cancel], "Options become choices")
        try require(tools(events).first { $0.name == "AskUserQuestion" && !$0.summary.isEmpty }?.summary == "Do you prefer red or blue?", "Question tool summary is its text")
        let line = try lines("question").first { $0["request"]?["subtype"]?.string == "can_use_tool" }
        let reply = ClaudeRuntimeApproval(requestID: approval.id, request: line?["request"] ?? nil).reply(.answer("Blue"))
        let response = reply["response"]?["response"]
        try require(reply["type"]?.string == "control_response" && reply["response"]?["request_id"]?.string == approval.id, "Reply targets the request")
        try require(response?["behavior"]?.string == "allow", "Answer allows the tool")
        try require(response?["updatedInput"]?["answers"]?["Do you prefer red or blue?"]?.string == "Blue", "Answer is keyed by question")
        try require(response?["updatedInput"]?["questions"]?.array?.count == 1, "Questions are kept in the input")
        print("PASS Claude runtime questions")
    }

    static func interrupts() throws {
        let streaming = events(try run("interrupt", interruptAfterStart: true).outputs)
        try require(streaming.last == .turnEnded(id: nil, outcome: .interrupted, error: nil), "Aborted streaming ends as interrupted without error")
        let pending = events(try run("interrupt-approval").outputs)
        let approval = approvals(pending).first
        try require(approval != nil && pending.contains(.approvalResolved(id: approval!.id)), "control_cancel_request withdraws the approval")
        try require(tools(pending).last?.state == .failed && outcomes(pending) == [.interrupted], "Aborted tools end as interrupted")
        print("PASS Claude runtime interrupts")
    }

    static func queuedTurns() throws {
        let events = events(try run("queued").outputs)
        let turns = events.filter { if case .turnStarted = $0 { true } else if case .turnEnded = $0 { true } else { false } }
        try require(turns == [.turnStarted(id: nil), .turnEnded(id: nil, outcome: .completed, error: nil),
                              .turnStarted(id: nil), .turnEnded(id: nil, outcome: .completed, error: nil)], "Queued message runs as its own turn")
        let streamed = texts(events)
        let first = streamed.filter { $0.id == streamed.first?.id }
        try require(first.count > 2 && zip(first, first.dropFirst()).allSatisfy { $1.text.hasPrefix($0.text) }, "Deltas accumulate under one ID")
        try require(streamed.last?.text.contains("BANANA") == true, "Queued turn text is reported")

        var mapper = ClaudeRuntimeMapper()
        let queued = try lines("queued").map { line -> RuntimeJSON in
            guard line["type"]?.string == "result", line["result_index"]?.int == 0, var object = line.object else { return line }
            object["queued_turn_count"] = 1
            return .object(object)
        }
        let pending = self.events(mapper.beginTurn().map(ClaudeRuntimeOutput.event) + queued.flatMap { mapper.consume($0) })
        let boundaries = pending.filter { if case .turnStarted = $0 { true } else if case .turnEnded = $0 { true } else { false } }
        try require(boundaries == [.turnStarted(id: nil), .turnEnded(id: nil, outcome: .completed, error: nil)],
                    "A result with queued messages keeps the turn running until the last one: \(boundaries)")
        try require(texts(pending).last?.text.contains("BANANA") == true, "The queued reply still streams")
        print("PASS Claude runtime queued turns and streaming")
    }

    static func history() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/journal.jsonl"))
        let events = ClaudeRuntimeHistory.events(in: data)
        guard case .userMessage(_, let prompt) = events.first else { throw NSError(domain: "History starts with the prompt", code: 1) }
        try require(prompt.hasPrefix("Create an empty file named approve.txt"), "History replays the prompt")
        try require(tools(events).last?.state == .completed && tools(events).last?.summary == "touch approve.txt", "History replays tools")
        try require(texts(events).last?.text == "done", "History replays assistant text")
        try require(!events.contains { if case .turnStarted = $0 { true } else { false } }, "History has no live turn")
        var mapper = ClaudeRuntimeMapper()
        let hidden = mapper.replay(["type": "user", "uuid": "m", "isMeta": true, "message": ["content": "PRIVATE"]])
            + mapper.replay(["type": "user", "uuid": "i", "message": ["content": [["type": "text", "text": "[Request interrupted by user]"]]]])
            + mapper.replay(["type": "assistant", "isSidechain": true, "message": ["id": "s", "content": [["type": "text", "text": "side"]]]])
            + mapper.replay(["type": "assistant", "message": ["id": "a", "content": [["type": "tool_use", "id": "t", "name": "Bash", "input": ["command": "ls"]]]]])
        try require(hidden.count == 1, "Meta, interruption markers and sidechains are hidden")
        try require(tools(mapper.finishReplay()).first?.state == .failed, "Unfinished history tools fail")
        try require(ClaudeRuntimeHistory.encoded("/private/tmp/a.b_c") == "-private-tmp-a-b-c", "Project folder encoding matches Claude Code")
        print("PASS Claude runtime history replay")
    }

    static func encoding() throws {
        var mapper = ClaudeRuntimeMapper()
        _ = mapper.beginTurn()
        let request: RuntimeJSON = ["type": "control_request", "request_id": "r1", "request": [
            "subtype": "can_use_tool", "tool_name": "Bash", "input": ["command": "touch x"], "tool_use_id": "t1",
            "permission_suggestions": [
                ["type": "addRules", "rules": [["toolName": "Bash", "ruleContent": "touch x *"]], "behavior": "allow", "destination": "localSettings"],
                ["type": "addDirectories", "directories": ["/tmp/heka-fixture"], "destination": "session"],
                ["type": "setMode", "mode": "acceptEdits", "destination": "session"]]]]
        func reply(_ response: AgentApprovalResponse) throws -> RuntimeJSON? {
            _ = mapper.consume(request)
            return try mapper.respond(to: "r1", with: response)["response"]?["response"]
        }
        let once = try reply(.decision(.allowOnce))
        try require(once == ["behavior": "allow", "updatedInput": ["command": "touch x"], "toolUseID": "t1"], "Allow once echoes the input")
        let session = try reply(.decision(.allowForSession))?["updatedPermissions"]?.array ?? []
        try require(session.count == 2 && session.allSatisfy { $0["destination"]?.string == "session" && $0["type"]?.string != "setMode" },
                    "Session approval keeps rules for this session only")
        let denied = try reply(.decision(.deny)), cancelled = try reply(.decision(.cancel))
        try require(denied?["behavior"] == "deny" && denied?["interrupt"] == false, "Deny lets Claude continue")
        try require(cancelled?["interrupt"] == true, "Cancel stops the turn")
        let feedback = try reply(.answer("Use mkdir instead"))
        try require(feedback?["behavior"]?.string == "deny" && feedback?["message"]?.string == "Use mkdir instead", "An answer to a permission is feedback")
        do {
            _ = try mapper.respond(to: "r1", with: .decision(.allowOnce))
            throw NSError(domain: "Second answer accepted", code: 1)
        } catch let error as AgentRuntimeError {
            try require(error == .unknownApproval, "A decision resolves once")
        }
        let questions = ClaudeRuntimeApproval(requestID: "q", request: ["tool_name": "AskUserQuestion", "input": ["questions": [
            ["question": "One?", "options": [["label": "A"], ["label": "B"]]], ["question": "Two?", "options": [["label": "C"], ["label": "D"]]]]]])
        try require(questions.answered("A\nD")["answers"] == ["One?": "A", "Two?": "D"], "One answer line per question")
        let parts = questions.approval.questions ?? []
        try require(parts.map(\.title) == ["One?", "Two?"] && parts.map(\.choices) == [["A", "B"], ["C", "D"]]
                        && Set(parts.map(\.id)).count == 2 && questions.approval.choices.isEmpty,
                    "Several questions each keep their own choices")
        try require(questions.answered([AgentApproval.line(picking: ["A", "B"], adding: "x\ny"), "D"].joined(separator: "\n"))["answers"]
                        == ["One?": "A, B, x y", "Two?": "D"], "Each question answers on its own line")

        let several = ClaudeRuntimeApproval(requestID: "m", request: ["tool_name": "AskUserQuestion", "input": ["questions": [
            ["question": "Which?", "multiSelect": true, "options": [["label": "A", "description": "First"], ["label": "B"]]]]]])
        try require(several.approval.allowsSeveralChoices && several.approval.detail(of: "A") == "First" && several.approval.detail == nil
                        && several.answered("A\nB")["answers"] == ["Which?": "A, B"],
                    "A multiple-choice question keeps its option descriptions and joins the picks")
        try require(several.approval.questions == nil && several.approval.id == "m", "A single question stays flat")
        let edit = ClaudeRuntimeApproval(requestID: "e", request: ["tool_name": "Edit", "input": ["file_path": "/a.swift", "old_string": "a", "new_string": "b"]])
        try require(edit.approval.kind == .fileChange && edit.approval.diff == "-a\n+b" && edit.approval.paths == ["/a.swift"], "Edits show a diff")
        try require(ClaudeRuntimeMessage.user("hi") == ["type": "user", "session_id": "", "parent_tool_use_id": nil, "message": ["role": "user", "content": "hi"]], "User turn shape")
        try require(ClaudeRuntimeMessage.interrupt(requestID: "req_2")["request"]?["subtype"] == "interrupt", "Interrupt shape")
        print("PASS Claude runtime response encoding")
    }

    static func lifecycle() throws {
        var mapper = ClaudeRuntimeMapper()
        let unsupported = mapper.consume(["type": "control_request", "request_id": "x", "request": ["subtype": "elicitation"]])
        try require(unsupported == [.unsupportedRequest(requestID: "x", subtype: "elicitation")], "Unknown requests are refused, not left waiting")
        try require(mapper.consume(["type": "result", "subtype": "error_during_execution", "is_error": true, "errors": ["No conversation"]]) == [.event(.notice("No conversation"))], "Result outside a turn is a notice")
        _ = mapper.consume(["type": "control_request", "request_id": "p", "request": ["subtype": "can_use_tool", "tool_name": "Bash", "input": ["command": "ls"]]])
        try require(mapper.isTurnRunning, "A permission request starts a turn")
        let ended = mapper.processEnded(stopping: false, error: "crash")
        try require(ended == [.approvalResolved(id: "p"), .turnEnded(id: nil, outcome: .failed, error: "crash")], "Exit mid-turn fails the turn")
        let failed = ClaudeRuntimeMapper().beginTurnThen(["type": "result", "subtype": "success", "is_error": true, "result": "API Error: 500"])
        try require(failed.last == .event(.turnEnded(id: nil, outcome: .failed, error: "API Error: 500")), "API errors fail the turn")
        let start = AgentRuntimeStart(directory: "/tmp", model: "default")
        try require(ClaudeRuntime.arguments(for: start, sessionID: "s").suffix(2) == ["--session-id", "s"], "New sessions get a chosen ID")
        let resume = AgentRuntimeStart(directory: "/tmp", resume: "s", model: "haiku")
        let arguments = ClaudeRuntime.arguments(for: resume, sessionID: "s")
        try require(arguments.contains("--resume") && arguments.suffix(2) == ["--model", "haiku"], "Resume and model are passed")
        try require(arguments.contains("stdio") && !arguments.contains("--bare") && !arguments.contains("--setting-sources"), "Claude Code keeps its own settings")
        print("PASS Claude runtime lifecycle")
    }
}

extension ClaudeRuntimeTests {
    static func sessionIdentity() throws {
        var mapper = ClaudeRuntimeMapper()
        mapper.adopt(sessionID: "a")
        let same = mapper.consume(["type": "system", "subtype": "init", "session_id": "a"])
        try require(same.isEmpty, "The chosen session ID is not announced twice")
        let moved = mapper.consume(["type": "system", "subtype": "init", "session_id": "b", "model": "claude-haiku-5-5"])
        try require(moved.first == .event(.sessionStarted(id: "b")) && mapper.sessionID == "b", "A new session ID from system/init is announced")
        let bypass = ClaudeRuntime.arguments(for: AgentRuntimeStart(directory: "/tmp", skipsPermissions: true), sessionID: "s")
        try require(bypass.contains("bypassPermissions"), "Skipping permissions uses the bypass mode")
        print("PASS Claude runtime session identity")
    }

    static func optionsMapping() throws {
        let initialize: RuntimeJSON = [
            "models": [["value": "default", "displayName": "Default", "supportedEffortLevels": ["low", "max"]],
                       ["value": "haiku", "displayName": "Haiku", "supportsEffort": false, "supportedEffortLevels": ["low"]]],
            "commands": [["name": "compact", "description": "Summarize", "argumentHint": " <focus> "], ["name": "effort", "description": "Effort"],
                         ["name": "_internal", "description": "Hidden"]]]
        let models = ClaudeRuntimeOptions.models(in: initialize)
        try require(models == [NativeAgentModel(id: "default", name: "Default", efforts: ["low", "max"], isDefault: true),
                               NativeAgentModel(id: "haiku", name: "Haiku")], "Models and their efforts come from initialize")
        let commands = ClaudeRuntimeOptions.commands(in: initialize)
        try require(commands == [NativeAgentCommand(name: "compact", summary: "Summarize", argument: "<focus>")], "Picker and internal commands are left out")
        let settings: RuntimeJSON = ["effective": ["model": "opus"], "applied": ["effort": "high"]]
        let options = ClaudeRuntimeOptions.options(models: models, commands: commands, chosen: nil, settings: settings)
        try require(options.model == "default" && options.effort == "high", "An effective model outside the list falls back to the default row")
        try require(ClaudeRuntimeOptions.options(models: models, commands: [], chosen: "haiku", settings: nil).model == "haiku", "A chosen model wins")
        try require(ClaudeRuntimeOptions.versionOnLatestChannel("2.1.352", settings: settings) == "2.1.352"
                    && ClaudeRuntimeOptions.versionOnLatestChannel("2.1.352", settings: ["effective": ["autoUpdatesChannel": "stable"]]) == nil,
                    "The stable channel is never compared with the latest release")
        let arguments = ClaudeRuntime.arguments(for: AgentRuntimeStart(directory: "/tmp", model: "default", effort: "max"), sessionID: "s")
        try require(!arguments.contains("--model") && arguments.suffix(2) == ["--effort", "max"], "The default row launches without --model and the effort is passed")
        try require(ClaudeRuntimeMessage.setModel("sonnet", requestID: "r")["request"] == ["subtype": "set_model", "model": "sonnet"], "set_model shape")
        let modeMessage = ClaudeRuntimeMessage.setPermissionMode("plan", requestID: "r")
        try require(modeMessage == ["type": "control_request", "request_id": "r", "request": ["subtype": "set_permission_mode", "mode": "plan"]], "set_permission_mode shape")
        let planned = ClaudeRuntime.arguments(for: AgentRuntimeStart(directory: "/tmp", mode: "plan"), sessionID: "s")
        try require(planned.firstIndex(of: "--permission-mode").map { planned[$0 + 1] } == "plan" && !planned.contains("--allow-dangerously-skip-permissions")
                    && planned.suffix(2) == ["--session-id", "s"], "A saved mode launches the session in it")
        let bypassed = ClaudeRuntime.arguments(for: AgentRuntimeStart(directory: "/tmp", mode: "bypassPermissions"), sessionID: "s")
        try require(bypassed.filter { $0 == "--permission-mode" }.count == 1 && !bypassed.contains("--allow-dangerously-skip-permissions"), "Bypass is launched once, without the opt-in flag")
        let plain = ClaudeRuntime.arguments(for: AgentRuntimeStart(directory: "/tmp"), sessionID: "s")
        try require(!plain.contains("--permission-mode") && !plain.contains("--allow-dangerously-skip-permissions"), "A default launch never opts into bypass")
        let skipped = ClaudeRuntime.arguments(for: AgentRuntimeStart(directory: "/tmp", mode: "plan", skipsPermissions: true), sessionID: "s")
        try require(skipped.firstIndex(of: "--permission-mode").map { skipped[$0 + 1] } == "plan" && skipped.contains("--allow-dangerously-skip-permissions"),
                    "An explicit mode wins over skipping permissions, which still allows switching to bypass")
        let allModes = ClaudeRuntimeOptions.modes(allowingBypass: true)
        try require(allModes.map(\.id) == ["default", "acceptEdits", "plan", "bypassPermissions"] && allModes.allSatisfy { !$0.systemImage.isEmpty && !$0.summary.isEmpty },
                    "Claude offers four modes with an icon and a summary")
        try require(ClaudeRuntimeOptions.modes(allowingBypass: false).map(\.id) == ["default", "acceptEdits", "plan"]
                    && !ClaudeRuntimeOptions.options(models: models, commands: [], chosen: nil, settings: nil).modes.contains { $0.id == "bypassPermissions" },
                    "Bypass is offered only when the user allows skipping permissions")
        try require(ClaudeRuntimeOptions.mode(in: ["current_permission_mode": "manual"]) == "default" && ClaudeRuntimeOptions.mode(in: [:]) == nil, "The initialize response gives the current mode")
        try require(ClaudeRuntimeOptions.options(models: models, commands: [], chosen: nil, settings: nil, mode: "plan").mode == "plan", "Options carry the current mode")
        var modeMapper = ClaudeRuntimeMapper()
        try require(modeMapper.consume(["type": "system", "subtype": "status", "status": nil, "permissionMode": "acceptEdits"]) == [.permissionMode("acceptEdits")], "A status message reports the mode")
        try require(modeMapper.consume(["type": "system", "subtype": "init", "session_id": "x", "permissionMode": "plan"]).contains(.permissionMode("plan")), "The init message reports the mode")
        try require(ClaudeRuntimeMessage.setEffort("low", requestID: "r")["request"]?["settings"] == ["effortLevel": "low"], "Effort goes through the flag settings")
        print("PASS Claude runtime options mapping")
    }

    static func reportsAndSwitchesOptions() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "heka-claude-fake-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appending(path: "fake-claude")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/fake-claude.py"), to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let runtime = ClaudeRuntime(executableName: executable.path, initializeTimeout: .seconds(20))
        let reports = Task {
            var found: [NativeAgentOptions] = []
            for await event in runtime.events { if case .nativeOptions(let options) = event { found.append(options) } }
            return found
        }
        _ = try await runtime.start(AgentRuntimeStart(directory: folder.path, effort: "low"))
        try await runtime.setOptions(model: "sonnet", effort: "high")
        try await runtime.setOptions(model: "haiku", effort: nil)
        try await runtime.setMode("plan")
        do {
            try await runtime.setMode("nonsense")
            throw NSError(domain: "An unknown mode was accepted", code: 1)
        } catch AgentRuntimeError.protocolError(let message) {
            try require(message == "invalid_mode", "Claude's refusal of a mode is reported: \(message)")
        }
        do {
            try await runtime.setOptions(model: "missing", effort: nil)
            throw NSError(domain: "An unknown model was accepted", code: 1)
        } catch AgentRuntimeError.protocolError(let message) {
            try require(message.contains("missing"), "Claude's refusal is reported: \(message)")
        }
        await runtime.stop()
        let found = await reports.value
        try require(found.first?.model == "default" && found.first?.effort == "low" && found.first?.models.count == 3, "Options after start: \(found)")
        try require(found.first?.commands.map(\.name) == ["compact", "review-pr", "mcp", "skills", "memory", "permissions", "hooks", "status", "tasks"],
                    "Claude's own commands and the panel commands are reported: \(found.first?.commands.map(\.name) ?? [])")
        try require(found.first?.commands.filter(\.opensPanel).map(\.name).first == "mcp", "Panel commands are marked")
        try require(found.dropFirst().first?.model == "sonnet" && found.dropFirst().first?.effort == "high", "Switching applies model and effort: \(found)")
        try require(found.first?.mode == "default" && found.first?.modes.map(\.id) == ["default", "acceptEdits", "plan"], "Modes are reported after start, without bypass unless allowed: \(found)")
        try require(found.last?.mode == "plan" && found.last?.model == "haiku", "The mode switch is reported and keeps the model: \(found)")
        try require(found.filter { $0.mode == "plan" }.count == 1, "A confirmed switch is reported once: \(found)")
        let requests = try String(contentsOf: folder.appending(path: "requests.log"), encoding: .utf8)
        try require(requests.contains("\"--effort\", \"low\"") && requests.contains("\"set_model\"") && requests.contains("\"apply_flag_settings\""),
                    "The CLI received the launch effort and the control requests")
        try require(requests.contains("\"set_permission_mode\"") && requests.contains("\"mode\":\"plan\""), "The CLI received the mode switch")
        print("PASS Claude runtime options")
    }

    static func stopBeforeStart() async throws {
        let runtime = ClaudeRuntime(executableName: "heka-missing-claude")
        await runtime.stop()
        do {
            _ = try await runtime.start(AgentRuntimeStart(directory: "/tmp"))
            throw NSError(domain: "A stopped runtime started", code: 1)
        } catch let error as AgentRuntimeError {
            try require(error == .exited(nil), "A stopped runtime refuses to start: \(error)")
        }
        print("PASS Claude runtime stop before start")
    }
}

extension ClaudeRuntimeTests {
    static func panelFixture() throws -> RuntimeJSON {
        try RuntimeJSON(data: Data(contentsOf: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/panels.json")))
    }

    static func items(_ panel: AgentPanel) -> [AgentPanel.Item] {
        panel.sections.flatMap(\.items)
    }

    static func panelMapping() throws {
        let fixture = try panelFixture()
        let mcp = ClaudeRuntimePanels.mcp(fixture["mcp_status"])
        try require(mcp.id == "mcp" && mcp.sections.map(\.id) == ["user", "plugin", "claudeai"], "Servers are grouped by scope: \(mcp.sections.map(\.id))")
        let docs = items(mcp).first { $0.id == "claude.ai Claude Docs" }
        try require(docs?.state == .on && docs?.primaryAction == "disable" && docs?.actions.map(\.id) == ["reconnect"], "A connected server can be turned off or reconnected")
        try require(docs?.detail?.contains("Claude Docs 0.1.0") == true, "Server info is in the detail")
        let stripe = items(mcp).first { $0.id == "plugin:stripe:stripe" }
        try require(stripe?.actions.map(\.id) == ["authenticate", "reconnect"], "A server that needs authentication offers it")
        let github = items(mcp).first { $0.id == "plugin:github:github" }
        try require(github?.detail?.hasPrefix("Error POSTing") == true, "A failed server shows its error")
        let xcode = items(mcp).first { $0.id == "xcode" }
        try require(xcode?.state == .off && xcode?.primaryAction == "enable" && xcode?.actions.isEmpty == true, "A disabled server can only be turned on")

        let summaries = ["find-skills": "Find skills", "dataviz": "Charts"]
        let skills = ClaudeRuntimePanels.skills(context: fixture["get_context_usage"], settings: fixture["get_settings"], overrides: ["dataviz": "off"],
                                                summaries: summaries, remembered: [:])
        let skillItems = items(skills)
        try require(skillItems.first { $0.id == "find-skills" }?.state == .on && skillItems.first { $0.id == "find-skills" }?.subtitle == "Find skills",
                    "Loaded skills are on with their description")
        try require(skillItems.first { $0.id == "dataviz" }?.state == .off && skillItems.first { $0.id == "pdf" }?.state == .off,
                    "Session and settings overrides turn skills off")
        try require(skillItems.first { $0.id == "find-skills" }?.actions.map(\.id) == ["use"] && skills.actions.map(\.id) == ["reload"], "Skills can be used and reloaded")
        try require(skills.sections.last?.footer != nil, "The session-only toggle is explained")

        let context = ClaudeRuntimeReports.context(fixture["get_context_usage"])
        try require(context.sections.map(\.id) == ["categories", "memory", "skills", "agents", "mcp"], "Context sections: \(context.sections.map(\.id))")
        try require(context.sections[0].items.first?.id == "system_prompt" && context.sections[0].items.contains { $0.badges.count == 1 }, "Categories keep their IDs and deferred badges")
        try require(context.message?.contains("claude-opus-5-5") == true && context.sections[0].footer != nil, "Model and auto-compact are shown")

        let usage = ClaudeRuntimeReports.usage(fixture["get_usage"])
        try require(usage.sections.map(\.id) == ["session", "limits"], "Usage shows the session and plan limits")
        try require(usage.sections[0].items.contains { $0.id == "model:claude-opus-5-5" }, "Per-model usage is listed")
        try require(usage.sections[1].items.map(\.id) == ["five_hour", "seven_day"] && usage.sections[1].items[0].subtitle?.contains("%") == true,
                    "Rate-limit windows are listed: \(usage.sections[1].items.map(\.id))")

        let permissions = ClaudeRuntimeReports.permissions(fixture["list_permission_rules"])
        try require(permissions.sections.map(\.id) == ["allow", "deny", "directories"], "Rules are grouped by behavior")
        try require(permissions.sections[0].items[1].subtitle == "Edit files in this session" && permissions.sections[1].items[0].badges.count == 2,
                    "Rule descriptions and badges are kept")
        try require(permissions.sections.allSatisfy { $0.items.allSatisfy { $0.actions.isEmpty && $0.primaryAction == nil } }, "Permissions are read-only")

        let hooks = ClaudeRuntimeReports.hooks(fixture["get_hooks_listing"])
        try require(hooks.sections.map(\.id) == ["PreToolUse", "Stop"] && hooks.sections[1].items[0].state == .disabled, "Hooks are grouped by event")
        try require(hooks.sections[0].items[0].detail?.contains("~/bin/lint-guard") == true, "The hook command is in the detail")

        let memory = ClaudeRuntimePanels.memory(fixture["get_context_usage"], contents: ["/Users/me/.claude/CLAUDE.md": "@RTK.md"])
        try require(items(memory).count == 2 && items(memory)[0].detail == "@RTK.md" && memory.actions.count == 2, "Memory files and their contents are listed")

        let agents = ClaudeRuntimePanels.agents(fixture["initialize"]?["agents"]?.array ?? [], context: fixture["get_context_usage"])
        try require(agents.sections.map(\.id) == ["custom", "builtin"] && items(agents).first?.id == "swift-reviewer", "Custom agents come first")
        try require(items(agents).first?.actions.first?.input != nil && agents.actions.first?.input != nil, "Agents can be asked and created")

        let styles = ClaudeRuntimePanels.outputStyles(["default", "Concise"], current: "Concise")
        try require(items(styles).map(\.state) == [.unselected, .selected], "The current output style is selected")

        let tasks = ClaudeRuntimePanels.tasks(fixture["background_tasks_changed"]?["tasks"]?.array ?? [], outputs: ["b1": "ok"])
        try require(items(tasks).map(\.id) == ["b1", "a1"] && items(tasks)[0].detail == "ok", "Background tasks are listed with their output")
        try require(items(tasks)[0].actions.map(\.id) == ["output", "stop"] && items(tasks)[1].actions.map(\.id) == ["stop"], "Only shell tasks have output")
        try require(ClaudeRuntimePanels.tasks([], outputs: [:]).message != nil, "An empty task list says so")

        let status = ClaudeRuntimeReports.status(ClaudeRuntimeReports.Status(version: "2.1.332", sessionID: "s", directory: "/tmp/x", permissionMode: "default"),
                                                 settings: fixture["get_settings"], servers: fixture["mcp_status"])
        try require(items(status).map(\.id) == ["version", "session", "directory", "model", "effort", "permission-mode", "mcp"], "Status rows: \(items(status).map(\.id))")
        print("PASS Claude runtime panel mapping")
    }

    static func panelRequests() throws {
        try require(ClaudeRuntimePanelKind(RuntimeSlashInvocation("/mcp")!) == .mcp, "/mcp opens a panel")
        try require(ClaudeRuntimePanelKind(RuntimeSlashInvocation("/mcp reconnect docs")!) == nil, "/mcp with arguments goes to Claude")
        try require(ClaudeRuntimePanelKind(RuntimeSlashInvocation("/output-style")!) == .outputStyle, "/output-style opens a panel")
        try require(ClaudeRuntimePanelKind(RuntimeSlashInvocation("/compact")!) == nil, "/compact is not a panel")
        let toggle = try ClaudeRuntimePanelAction(AgentPanelRequest(panelID: "mcp", itemID: "docs", actionID: "disable"))
        try require(ClaudeRuntimeMessage.panelRequest(toggle, skillOverrides: [:]) == ["subtype": "mcp_toggle", "serverName": "docs", "enabled": false], "mcp_toggle shape")
        let skill = try ClaudeRuntimePanelAction(AgentPanelRequest(panelID: "skills", itemID: "pdf", actionID: "disable"))
        try require(ClaudeRuntimeMessage.panelRequest(skill, skillOverrides: ["pdf": "off", "docs": "on"])
                    == ["subtype": "apply_flag_settings", "settings": ["skillOverrides": ["pdf": "off", "docs": "on"]]], "Skill toggles send every session override")
        let style = try ClaudeRuntimePanelAction(AgentPanelRequest(panelID: "output-style", itemID: "Concise", actionID: "select"))
        try require(ClaudeRuntimeMessage.panelRequest(style, skillOverrides: [:])?["source"] == "localSettings", "Output styles are saved like /config")
        let use = try ClaudeRuntimePanelAction(AgentPanelRequest(panelID: "skills", itemID: "pdf", actionID: "use"))
        try require(use.prompt == "/pdf", "Using a skill sends its command")
        let ask = try ClaudeRuntimePanelAction(AgentPanelRequest(panelID: "agents", itemID: "Plan", actionID: "ask", input: " map it "))
        try require(ask.prompt?.contains("map it") == true, "Asking an agent sends a prompt")
        for request in [AgentPanelRequest(panelID: "mcp", actionID: "disable"), AgentPanelRequest(panelID: "agents", itemID: "Plan", actionID: "ask", input: " "),
                        AgentPanelRequest(panelID: "nope", actionID: "reload"), AgentPanelRequest(panelID: "permissions", itemID: "x", actionID: "remove")] {
            do {
                _ = try ClaudeRuntimePanelAction(request)
                throw NSError(domain: "Invalid request accepted: \(request)", code: 1)
            } catch AgentRuntimeError.protocolError {}
        }
        print("PASS Claude runtime panel requests")
    }

    static func panelsThroughRuntime() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "heka-claude-panels-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let executable = folder.appending(path: "fake-claude")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/fake-claude.py"), to: executable)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "Tests/fixtures/runtime/claude/panels.json"), to: folder.appending(path: "panels.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let runtime = ClaudeRuntime(executableName: executable.path, initializeTimeout: .seconds(20))
        let drain = Task { for await _ in runtime.events {} }
        _ = try await runtime.start(AgentRuntimeStart(directory: folder.path))
        let compact = try await runtime.openPanel(RuntimeSlashInvocation("/compact")!)
        try require(compact == nil, "Other commands are sent to Claude")
        let mcp = try await runtime.openPanel(RuntimeSlashInvocation("/mcp")!)
        try require(mcp.map { items($0).first { $0.id == "claude.ai Claude Docs" }?.state } == .on, "/mcp lists the servers")
        let off = try await runtime.performPanel(AgentPanelRequest(panelID: "mcp", itemID: "claude.ai Claude Docs", actionID: "disable"))
        guard case .panel(let disabled) = off else { throw NSError(domain: "Toggle closed the panel", code: 1) }
        try require(items(disabled).first { $0.id == "claude.ai Claude Docs" }?.state == .off, "Turning a server off refreshes the panel")
        let on = try await runtime.performPanel(AgentPanelRequest(panelID: "mcp", itemID: "claude.ai Claude Docs", actionID: "enable"))
        guard case .panel(let enabled) = on else { throw NSError(domain: "Toggle closed the panel", code: 1) }
        try require(items(enabled).first { $0.id == "claude.ai Claude Docs" }?.state == .on, "Turning it back on restores it")
        do {
            _ = try await runtime.performPanel(AgentPanelRequest(panelID: "mcp", itemID: "xcode", actionID: "reconnect"))
            throw NSError(domain: "A failed reconnect succeeded", code: 1)
        } catch AgentRuntimeError.protocolError(let message) {
            try require(message.contains("xcode"), "Claude's error is reported: \(message)")
        }
        let tasks = try await runtime.openPanel(RuntimeSlashInvocation("/tasks")!)
        try require(tasks.map(items)?.count == 2, "Background tasks come from Claude's events")
        let output = try await runtime.performPanel(AgentPanelRequest(panelID: "tasks", itemID: "b1", actionID: "output"))
        let fixtureTasks = try panelFixture()["background_tasks_changed"]?["tasks"]?.array ?? []
        try require(output == .panel(ClaudeRuntimePanels.tasks(fixtureTasks, outputs: ["b1": "ready on :3000"])),
                    "Task output is shown in the panel")
        guard case .panel(let stopped) = try await runtime.performPanel(AgentPanelRequest(panelID: "tasks", itemID: "b1", actionID: "stop")) else {
            throw NSError(domain: "Stop closed the panel", code: 1)
        }
        try require(items(stopped).map(\.id) == ["a1"], "A stopped task leaves the list")
        _ = try await runtime.performPanel(AgentPanelRequest(panelID: "skills", itemID: "find-skills", actionID: "disable"))
        let skills = try await runtime.openPanel(RuntimeSlashInvocation("/skills")!)
        try require(skills.map(items)?.first { $0.id == "find-skills" }?.state == .off, "A skill turned off stays listed as off")
        let style = try await runtime.performPanel(AgentPanelRequest(panelID: "output-style", itemID: "Concise", actionID: "select"))
        guard case .panel(let styles) = style else { throw NSError(domain: "Style closed the panel", code: 1) }
        try require(items(styles).first { $0.id == "Concise" }?.state == .selected, "The chosen style is selected")
        let prompt = try await runtime.performPanel(AgentPanelRequest(panelID: "skills", itemID: "dataviz", actionID: "use"))
        try require(prompt == .prompt("/dataviz"), "Using a skill closes the panel with a prompt")
        for name in ["context", "usage", "permissions", "hooks", "memory", "agents", "status"] {
            let panel = try await runtime.openPanel(RuntimeSlashInvocation("/\(name)")!)
            try require(panel?.id == name && panel?.sections.isEmpty == false, "/\(name) opens a panel")
        }
        await runtime.stop()
        drain.cancel()
        let requests = try String(contentsOf: folder.appending(path: "requests.log"), encoding: .utf8)
        try require(requests.contains("\"skillOverrides\":{\"find-skills\":\"off\"}") && requests.contains("\"outputStyle\":\"Concise\""),
                    "Skill and style changes reach Claude")
        print("PASS Claude runtime panels")
    }
}


extension ClaudeRuntimeMapper {
    func beginTurnThen(_ line: RuntimeJSON) -> [ClaudeRuntimeOutput] {
        var mapper = self
        return mapper.beginTurn().map(ClaudeRuntimeOutput.event) + mapper.consume(line)
    }
}

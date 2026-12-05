import Foundation

@main struct ChatJournalTests {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: message, code: 1) }
    }
    static func record(_ type: String, _ id: String, _ content: Any, meta: Bool = false) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: ["type": type, "uuid": id, "isMeta": meta, "message": ["content": content]], options: [.sortedKeys])
        data.append(10)
        return data
    }
    static func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: data)
    }
    @MainActor static func eventually(_ description: String, _ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw NSError(domain: description, code: 1)
    }

    static func line(_ object: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        data.append(10)
        return data
    }

    static func codexRollout() throws -> [Data] {
        let item = { (payload: [String: Any]) in try line(["type": "response_item", "payload": payload]) }
        return [
            try line(["type": "session_meta", "payload": ["id": "s1", "cwd": "/tmp"]]),
            try item(["type": "message", "role": "developer", "content": [["type": "input_text", "text": "PRIVATE POLICY"]]]),
            try item(["type": "message", "role": "user", "content": [["type": "input_text", "text": "<environment_context>\n<cwd>/tmp</cwd>\n</environment_context>"]]]),
            try item(["type": "message", "role": "user", "id": "u1", "content": [["type": "input_text", "text": "Corrige le bug"]]]),
            try item(["type": "reasoning", "summary": [["type": "summary_text", "text": "PRIVATE"]]]),
            try item(["type": "custom_tool_call", "call_id": "c1", "name": "exec", "input": "ls -la", "status": "completed"]),
            try item(["type": "custom_tool_call_output", "call_id": "c1", "output": [["type": "input_text", "text": "Script completed\nWall time 0.1 seconds\nOutput:\nREADME.md"]]]),
            try item(["type": "function_call", "call_id": "c2", "name": "shell", "arguments": #"{"command":["git","status"]}"#]),
            try item(["type": "function_call_output", "call_id": "c2", "output": #"{"output":"fatal: not a git repository","metadata":{"exit_code":128}}"#]),
            try line(["type": "event_msg", "payload": ["type": "item_completed", "item": ["type": "agent_message", "content": [["text": "DUPLICATE"]]]]]),
            try item(["type": "message", "role": "assistant", "id": "a1", "content": [["type": "output_text", "text": "Terminé."]]])
        ]
    }

    static func codexExecOutputs() throws -> [Data] {
        let item = { (payload: [String: Any]) in try line(["type": "response_item", "payload": payload]) }
        let output = { (call: String, text: String) in try item(["type": "custom_tool_call_output", "call_id": call, "output": [["type": "input_text", "text": text]]]) }
        return [
            try item(["type": "custom_tool_call", "call_id": "r", "name": "exec", "input": "npm run dev"]),
            try output("r", "Script running with cell ID 3\nWall time 1.0 seconds\nOutput:\nready"),
            try item(["type": "custom_tool_call", "call_id": "f", "name": "exec", "input": "false"]),
            try output("f", "Chunk ID: 1\nWall time: 0.0 seconds\nProcess exited with code 1\nOutput:\n"),
            try item(["type": "custom_tool_call", "call_id": "e", "name": "exec", "input": "touch done"]),
            try output("e", "Script completed\nWall time 0.0 seconds\nOutput:\n"),
            try item(["type": "custom_tool_call", "call_id": "x", "name": "shell_command", "input": "make"]),
            try output("x", "Exit code: 2\nWall time: 0.2 seconds\nOutput:\nmake: *** No rule"),
            try item(["type": "custom_tool_call", "call_id": "z", "name": "shell_command", "input": "true"]),
            try output("z", "Exit code: 0\nWall time: 0.1 seconds\nOutput:\n"),
            try item(["type": "custom_tool_call", "call_id": "t", "name": "exec", "input": "sleep 999"]),
            try output("t", "Script terminated\nWall time 30.0 seconds\nOutput:\n")
        ]
    }

    static func copilotEvents() throws -> [Data] {
        [
            try line(["type": "session.start", "id": "e0", "data": ["sessionId": "s1"]]),
            try line(["type": "user.message", "id": "e1", "data": ["content": "Ajoute un test"]]),
            try line(["type": "assistant.message", "id": "e2", "data": ["messageId": "m1", "content": "",
                                                                        "toolRequests": [["toolCallId": "t1", "name": "bash"]]]]),
            try line(["type": "tool.execution_start", "id": "e3", "data": ["toolCallId": "t1", "toolName": "bash", "arguments": ["command": "swift test"]]]),
            try line(["type": "tool.execution_complete", "id": "e4", "data": ["toolCallId": "t1", "success": false, "error": ["message": "1 test failed"]]]),
            try line(["type": "assistant.message", "id": "e5", "data": ["messageId": "m2", "content": "Un test échoue."]])
        ]
    }

    static func copilotModelOptions() throws {
        func options(_ events: [[String: Any]]) throws -> AgentOptionsReport {
            var decoder = CopilotChatDecoder()
            for (offset, event) in events.enumerated() { decoder.consume(try line(event), offset: UInt64(offset)) }
            return decoder.options
        }
        let silent = try options([["type": "user.message", "data": ["content": "Bonjour"]]])
        try require(silent == AgentOptionsReport(), "A Copilot journal without model events reports nothing")
        let resolved = try options([
            ["type": "session.start", "data": ["sessionId": "s"]],
            ["type": "session.model_change", "data": ["cause": "initial_resolution", "source": "automatic", "newModel": "claude-sonnet-5.5", "reasoningEffort": "medium"]]
        ])
        try require(resolved.copilot == CopilotModelState(choosing: CopilotModel(id: "claude-sonnet-5.5")), "The initially resolved model is the selected model")
        try require(resolved.resolved(defaults: AgentOptionsReport()).copilot?.shown.title == "Claude Sonnet 5.5", "Copilot model ids read as titles")
        let auto = try options([
            ["type": "session.start", "data": ["selectedModel": "auto"]],
            ["type": "session.auto_mode_resolved", "data": ["chosenModel": "gpt-6-luna"]],
            ["type": "assistant.message", "data": ["messageId": "m", "model": "gpt-6-luna", "content": "Oui"]]
        ])
        try require(auto.copilot?.shown == .automatic && auto.copilot?.running == CopilotModel(id: "gpt-6-luna"), "Auto keeps its selection and the model Copilot picked")
        try require(auto.copilot?.title == "Auto (GPT-6 Luna)", "Auto shows the model Copilot runs")
        let switched = try options([
            ["type": "session.start", "data": ["selectedModel": "auto"]],
            ["type": "session.auto_mode_resolved", "data": ["chosenModel": "gpt-6-luna"]],
            ["type": "session.model_change", "data": ["newModel": "grok-4.7"]],
            ["type": "assistant.message", "data": ["messageId": "m", "model": "grok-4.7", "content": "Oui"]]
        ])
        try require(switched.copilot == CopilotModelState(choosing: CopilotModel(id: "grok-4.7")), "/model changes are read from the journal")
        let trimmedAuto = try options([
            ["type": "session.model_change", "data": ["cause": "rate_limit", "source": "automatic", "newModel": "claude-sonnet-5"]],
            ["type": "assistant.message", "data": ["messageId": "m", "model": "claude-sonnet-5", "content": "Oui"]]
        ])
        try require(trimmedAuto.copilot == CopilotModelState(running: CopilotModel(id: "claude-sonnet-5")) && trimmedAuto.copilot?.title == "Claude Sonnet 5",
                    "An automatic switch read without the session start shows the running model without guessing the selection")
        let commanded = try options([
            ["type": "session.start", "data": ["sessionId": "s"]],
            ["type": "session.model_change", "data": ["cause": "initial_resolution", "source": "automatic", "newModel": "claude-sonnet-5.5", "reasoningEffort": "medium"]],
            ["type": "session.model_change", "data": ["source": "model_command", "newModel": "auto", "previousModel": "claude-sonnet-5.5", "previousReasoningEffort": "medium"]]
        ])
        try require(commanded.copilot == CopilotModelState(choosing: .automatic), "/model auto, as recorded by Copilot 1.0.112, selects Auto")
        let fromMessage = try options([["type": "assistant.message", "data": ["messageId": "m", "model": "gpt-5.3-codex", "content": "Oui"]]])
        try require(fromMessage.copilot?.title == "GPT-5.3 Codex", "A trimmed journal still shows the model of the replies")
        try require(CopilotModel(reported: "Fusion") == .automatic && CopilotModel(reported: " ") == nil, "Copilot Fusion is the automatic model")
        try require(CopilotModel(id: "mai-code-1.1-flash").title == "MAI Code 1.1 Flash" && CopilotModel(id: "claude-opus-4.8-fast").title == "Claude Opus 4.8 Fast",
                    "Model titles keep acronyms and versions")
        try require(CopilotModel(id: "gpt-6-luna").command == AgentCommand(text: "/model gpt-6-luna"), "A Copilot model is chosen with /model <id>")
        let unknown = CopilotModel(id: "future-model")
        try require(CopilotModel.choices(including: unknown).last == unknown && CopilotModel.choices(including: .automatic).first == .automatic
                    && CopilotModel.choices(including: .automatic).count == CopilotModel.catalog.count + 1, "The menu lists Auto, the catalog and an unknown running model")
        try require(SessionChatSource.copilot.supportsAgentOptions && SessionChatSource.copilot.models.isEmpty
                    && SessionChatSource.copilot.efforts(for: .opus).isEmpty && SessionChatSource.copilot.modelPickerCommand == nil,
                    "Copilot shows its own model menu, no Claude model or effort menu and no terminal picker")
        try require(!SessionChatSource.codex.supportsAgentOptions && !SessionChatSource.openCode.supportsAgentOptions && !SessionChatSource.terminal.supportsAgentOptions,
                    "Sources without readable options show no option menus")
        try require(SessionChatSource.claude.models == AgentModel.allCases && SessionChatSource.claude.efforts(for: .sonnet) == AgentModel.sonnet.efforts,
                    "Claude options are unchanged")
        let encoded = try JSONEncoder().encode(AgentOptions(copilot: auto.copilot))
        let decoded = try JSONDecoder().decode(AgentOptions.self, from: encoded)
        try require(decoded == AgentOptions(copilot: auto.copilot), "Copilot model state survives remote encoding")
        let legacy = try JSONDecoder().decode(AgentOptions.self, from: Data(#"{"model":"opus","effort":"high"}"#.utf8))
        try require(legacy == AgentOptions(model: .opus, effort: .high), "Options from an older Mac still decode")
        print("PASS Copilot model reports, titles, menu choices and remote encoding")
    }

    static func chatActivity() throws {
        try require(ChatActivity(status: .working, isSending: false, isEnabled: true).showsIndicator, "working agent shows the indicator")
        try require(ChatActivity(status: .ready, isSending: true, isEnabled: true).showsIndicator, "sending shows the indicator before the agent reacts")
        try require(ChatActivity(status: nil, isSending: true, isEnabled: true).showsIndicator, "sending shows the indicator without a known status")
        try require(!ChatActivity(status: .waitingForInput, isSending: false, isEnabled: true).showsIndicator, "approval prompts hide the indicator")
        try require(!ChatActivity(status: .ready, isSending: false, isEnabled: true).showsIndicator, "a ready agent hides the indicator")
        try require(!ChatActivity(status: nil, isSending: false, isEnabled: true).showsIndicator, "an unknown status hides the indicator")
        try require(!ChatActivity(status: .working, isSending: true, isEnabled: false).showsIndicator, "an ended session hides the indicator")
        try require(ChatActivity(subagent: .working).showsIndicator, "a working subagent shows the indicator")
        try require(!ChatActivity(subagent: .done).showsIndicator, "a finished subagent hides the indicator")
        try require(!ChatActivity(subagent: .stopped).showsIndicator, "a stopped subagent hides the indicator")
        print("PASS chat activity indicator visibility")
        try chatInterrupt()
    }

    static func chatInterrupt() throws {
        let idle = ChatActivity(status: .ready, isSending: false, isEnabled: true)
        let working = ChatActivity(status: .working, isSending: false, isEnabled: true)
        let sending = ChatActivity(status: .ready, isSending: true, isEnabled: true)
        try require(!idle.allowsInterrupt(from: .claude, status: .ready), "an idle agent hides Interrupt")
        try require(ChatActivity(status: nil, isSending: false, isEnabled: true).allowsInterrupt(from: .codex, status: nil), "an unknown status keeps Interrupt available")
        try require(working.allowsInterrupt(from: .claude, status: .working), "a working agent shows Interrupt")
        try require(sending.allowsInterrupt(from: .copilot, status: .ready), "a message being sent shows Interrupt")
        try require(idle.allowsInterrupt(from: .claude, status: .waitingForInput), "an approval prompt shows Interrupt")
        try require(idle.allowsInterrupt(from: .terminal, status: .ready), "a plain terminal always offers Escape")
        print("PASS chat interrupt visibility")
    }

    @MainActor static func main() async throws {
        try await agentChatSupport()
        try chatActivity()
        try scrollFollow()
        var decoder = ClaudeChatDecoder()
        let user = try record("user", "u1", "Bonjour 👋")
        decoder.consume(user, offset: 0)
        decoder.consume(user, offset: 0)
        decoder.consume(try record("user", "meta", "PRIVATE SYSTEM CONTEXT", meta: true), offset: 1)
        decoder.consume(try record("assistant", "a1", [["type": "thinking", "thinking": "PRIVATE"], ["type": "text", "text": "**Bonjour**\n```swift\nlet value = 1\n```"]]), offset: 2)
        decoder.consume(try record("assistant", "a2", [["type": "tool_use", "id": "call-1", "name": "Read", "input": ["file_path": "hello.swift"]]]), offset: 3)
        let before = decoder.messages
        decoder.consume(try record("user", "r1", [["type": "tool_result", "tool_use_id": "call-1", "content": "hello.swift", "is_error": false]], meta: true), offset: 4)
        try require(decoder.messages.count == 3, "User, assistant and tool are distinct; no echo or meta duplicates")
        try require(decoder.messages.last?.toolState == .completed, "Tool results complete the original tool row")
        try require(!decoder.messages.map(\.text).joined().contains("PRIVATE"), "No injected context or private thinking in the UI")
        let delta = SessionTranscriptDelta(previous: before, current: decoder.messages)
        try require(delta.append == nil && delta.messages.last?.toolState == .completed, "Tool metadata updates survive the remote delta even if text is unchanged")
        var notification = try JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "n1", "origin": ["kind": "task-notification"],
                                                                       "message": ["content": "<task-notification><task-id>1</task-id></task-notification>"]])
        notification.append(10)
        decoder.consume(notification, offset: 5)
        decoder.consume(try record("user", "n2", "<task-notification><status>completed</status></task-notification>"), offset: 6)
        try require(decoder.messages.count == 3, "Background task notifications are not shown as user messages")
        print("PASS Claude roles, stable IDs, tool results, meta filtering and remote metadata deltas")

        var optionsDecoder = ClaudeChatDecoder()
        try require(optionsDecoder.options.choice == AgentOptionsReport(), "A new Claude session reports no model or effort yet")
        var reply = try JSONSerialization.data(withJSONObject: ["type": "assistant", "uuid": "m1",
                                                                "message": ["model": "claude-sonnet-4-6", "content": "Hi"]])
        reply.append(10)
        optionsDecoder.consume(reply, offset: 0)
        try require(optionsDecoder.options.model == .sonnet, "The model reported by Claude replies is shown")
        optionsDecoder.consume(try record("user", "c1", "<command-name>/effort</command-name>\n<command-args>high</command-args>"), offset: 1)
        optionsDecoder.consume(try record("user", "c2", "<command-name>/model</command-name>\n<command-args>opus</command-args>"), offset: 2)
        try require(optionsDecoder.options.choice == AgentOptionsReport(model: .sonnet), "Sending /model or /effort doesn't change the options before Claude confirms them")
        optionsDecoder.consume(try record("user", "c1o", "<local-command-stdout>Set effort level to high (saved as your default for new sessions)</local-command-stdout>"), offset: 1)
        optionsDecoder.consume(try record("user", "c2o", "<local-command-stdout>Set model to Default (Opus 5.5)</local-command-stdout>"), offset: 2)
        try require(optionsDecoder.options.choice == AgentOptionsReport(model: .automatic, effort: .high), "Default (Opus …) is read as the default model")
        optionsDecoder.consume(reply, offset: 2)
        try require(optionsDecoder.options.model == .automatic, "Replies don't replace a confirmed default model")
        let launch = AgentOptionsReport(model: .opus)
        let earlier = AgentOptionsReport(model: .sonnet, modelReportedOffset: 10)
        try require(earlier.launched(withRecordsFrom: 100, options: launch).model == .opus, "--resume --model replaces a model reported before the process was attached")
        try require(AgentOptionsReport(model: .automatic, modelReportedOffset: 100).launched(withRecordsFrom: 100, options: launch).model == .automatic,
                    "A /model chosen after the process was attached stays")
        try require(AgentOptionsReport(model: .sonnet).launched(withRecordsFrom: 0, options: launch).model == .opus, "A model of unknown position gives way to --model")
        try require(earlier.launched(withRecordsFrom: 100, options: AgentOptionsReport()).model == .sonnet, "Without --model the journal's model stays")
        try require(AgentOptionsReport(model: .haiku).filling(AgentOptionsReport(model: .opus, modelReportedOffset: 3)).modelReportedOffset == nil,
                    "Filling keeps the position of the model it keeps")
        var positions = ClaudeChatDecoder()
        positions.consume(try record("user", "p1", "<local-command-stdout>Set model to Default (Opus 5.5)</local-command-stdout>"), offset: 42)
        try require(positions.options.modelReportedOffset == 42, "The decoder records where the model was reported")
        var efforts = ClaudeChatDecoder()
        for (index, text) in ["Set effort level to xhigh", "Set model to Haiku 4.5", "Set model to Opus 5.5"].enumerated() {
            efforts.consume(try record("user", "e\(index)", "<local-command-stdout>\(text)</local-command-stdout>"), offset: UInt64(index))
            if index == 1 { try require(efforts.options.resolved(defaults: AgentOptionsReport()).effort == .automatic, "Haiku shows no effort") }
        }
        try require(efforts.options.effort == .xhigh, "Switching through Haiku keeps the chosen effort")
        optionsDecoder.consume(try record("user", "c2a", "<local-command-stdout>Set effort level to \u{1B}[1m**high**\u{1B}[22m</local-command-stdout>"), offset: 2)
        try require(optionsDecoder.options.effort == .high, "Styled confirmations are read")
        optionsDecoder.consume(try record("user", "c2p", "<local-command-stdout>Set model to `Opus 5.5` and saved as your default for new sessions</local-command-stdout>"), offset: 2)
        try require(optionsDecoder.options.choice == AgentOptionsReport(model: .opus, effort: .high), "Confirmations update the options")
        optionsDecoder.consume(try record("user", "c3", "<local-command-stdout>Set model to `Fable 5.1` and saved as your default for new sessions</local-command-stdout>"), offset: 3)
        optionsDecoder.consume(try record("user", "c4", "<local-command-stdout>Set effort level to low (saved as your default for new sessions): Quick</local-command-stdout>"), offset: 4)
        try require(optionsDecoder.options.choice == AgentOptionsReport(model: .fable, effort: .low), "Choices made in Claude's interactive menus are read from their confirmation")
        optionsDecoder.consume(try record("user", "c5", "Please explain <command-name>/effort</command-name><command-args>max</command-args>"), offset: 5)
        try require(optionsDecoder.options.effort == .low, "A prompt quoting command tags doesn't change the options")
        try require(AgentModel(reported: "claude-mythos-5-2") == .mythos && AgentModel(reported: "gpt-9") == .automatic, "Unknown model families are not mistaken for the previous one")
        try require(AgentOptionsReport(effort: .low).resolved(defaults: AgentOptionsReport(model: .sonnet, effort: .max)) == AgentOptions(model: .sonnet, effort: .low),
                    "Claude's saved defaults fill unknown options")
        try require(optionsDecoder.messages.count == 2, "Option commands are not shown as messages, prompts quoting them are")
        try require(AgentOptionsReport(launchArguments: ["--model", "--resume", "x"]).model == nil, "An option is not read as the model")
        try require(AgentOptionsReport(launchArguments: ["--", "--model", "opus"]).model == nil, "Arguments after -- are not options")
        try require(AgentOptionsReport(launchArguments: ["--model", "opus", "--model=sonnet"]).model == .sonnet, "The last --model wins")
        try require(AgentOptionsReport(model: .sonnet, effort: .xhigh).resolved(defaults: AgentOptionsReport()).effort == .high, "Reported options show the effort Claude applies")
        try require(AgentOptionsReport(launchArguments: ["--effort=max", "--model", "sonnet"]) == AgentOptionsReport(model: .sonnet, effort: .max), "Launch options are read")
        try require(AgentEffort.xhigh.applied(within: AgentModel.sonnet.efforts) == .high && AgentEffort.max.applied(within: AgentModel.haiku.efforts) == .automatic,
                    "The effort shown after a model change is the one Claude applies")
        try require(AgentModel.haiku.efforts.isEmpty && !AgentModel.sonnet.efforts.contains(.xhigh), "Only supported effort levels are offered")
        try require(AgentModel.opus.command.input == Data("\u{15}/model opus\r".utf8), "Commands clear the prompt line before being submitted")
        print("PASS Claude model and effort options")

        var questions = ClaudeChatDecoder()
        let questionInput = try JSONSerialization.jsonObject(with: Data(#"""
{"questions":[{"question":"Où tournent les jobs : en local d'abord avec débordement vers le cloud, ou tout dans le cloud ?","header":"Mode","multiSelect":false,"options":[{"label":"Local + débordement (Recommandé)","description":"On garde les 2 slots du VPS (pas de démarrage à attendre, gratuit), et une VM est créée seulement quand ils sont pleins."},{"label":"Tout dans le cloud","description":"Chaque job a sa VM. Le VPS ne fait plus que le web, mais chaque job attend 1 à 2 minutes de démarrage."}]},{"question":"Combien de VM simultanées au maximum, pour plafonner la facture ?","header":"Plafond","multiSelect":false,"options":[{"label":"10","description":"Plafond prudent pour démarrer, modifiable par variable d'env."},{"label":"25","description":"Plus de marge."},{"label":"Illimité","description":"Aucun garde-fou sur le coût."}]},{"question":"As-tu déjà un projet Public Cloud Infomaniak avec ses identifiants OpenStack (fichier openrc / application credential) ?","header":"Accès","multiSelect":false,"options":[{"label":"Oui","description":"Je les mets dans .env. Tu codes avec des variables OS_* et on testera ensuite."},{"label":"Pas encore","description":"Code-le quand même, je créerai le projet plus tard."}]}]}
"""#.utf8))
        let questionCall = try record("assistant", "questions", [["type": "tool_use", "id": "ask", "name": "AskUserQuestion", "input": questionInput]])
        questions.consume(questionCall, offset: 0)
        questions.consume(questionCall, offset: 0)
        let pendingQuestions = questions.messages
        try require(pendingQuestions.count == 1, "Repeated question records keep one stable row")
        let parsed = pendingQuestions[0].userQuestions
        try require(parsed.count == 3 && parsed.map(\.header) == ["Mode", "Plafond", "Accès"],
                    "All three Claude questions are available for direct display")
        try require(parsed[0].options?.count == 2 && parsed[1].options?.count == 3 && parsed[2].options?.count == 2,
                    "Every choice survives decoding")
        try require(parsed[0].options?.first?.description?.contains("2 slots du VPS") == true && parsed[0].multiSelect == false,
                    "Question descriptions and selection mode survive decoding")
        let wire = try JSONDecoder().decode(SessionMessage.self, from: JSONEncoder().encode(pendingQuestions[0]))
        try require(wire.userQuestions == parsed, "Questions remain available over the remote protocol")
        questions.consume(try record("user", "answers", [["type": "tool_result", "tool_use_id": "ask", "content": "Mode: Local + débordement; Plafond: 10; Accès: Oui"]]), offset: 1)
        try require(questions.messages[0].userQuestions == parsed && questions.messages[0].toolState == .completed,
                    "Finishing the tool preserves questions alongside the answer")
        try require(SessionMessage(kind: .tool, text: "", title: "AskUserQuestion", detail: "{broken").userQuestions.isEmpty,
                    "Malformed questions fall back to the ordinary tool display")
        try require(SessionMessage(kind: .tool, text: "", title: "OtherTool", detail: pendingQuestions[0].detail).userQuestions.isEmpty,
                    "Other tools keep their normal display")
        let multiple = SessionMessage(kind: .tool, text: "", title: "AskUserQuestion",
                                      detail: #"{"questions":[{"question":"Choose","multiSelect":true,"options":[{"label":"A"}]}]}"#)
        try require(multiple.userQuestions.first?.multiSelect == true && multiple.userQuestions.first?.options?.first?.description == nil,
                    "Multiple selection and optional descriptions are supported")
        print("PASS Claude questions, choices, answers and remote serialization")

        let sidechain = try line(["type": "user", "uuid": "s1", "isSidechain": true, "agentId": "a1", "message": ["content": "Audit the release workflow"]])
        var session = ClaudeChatDecoder()
        session.consume(sidechain, offset: 0)
        var subagent = ClaudeSubagentChatDecoder()
        subagent.consume(sidechain, offset: 0)
        try require(session.messages.isEmpty && subagent.messages.map(\.text) == ["Audit the release workflow"],
                    "Sidechain records stay out of the session but form the subagent conversation")
        print("PASS Claude subagent journals")

        var codex = CodexChatDecoder()
        for (offset, line) in try codexRollout().enumerated() { codex.consume(line, offset: UInt64(offset)) }
        try require(codex.messages.map(\.kind) == [.input, .tool, .tool, .assistant], "Codex user, tool calls and reply, without injected context or events")
        try require(codex.messages[0].text == "Corrige le bug", "Codex user text")
        try require(codex.messages[1].title == "exec" && codex.messages[1].toolState == .completed && codex.messages[1].text == "README.md",
                    "Codex custom tool output completes its call")
        try require(codex.messages[2].title == "shell" && codex.messages[2].toolState == .failed && codex.messages[2].text == "fatal: not a git repository",
                    "Codex legacy shell output with a non-zero exit code fails its call")
        try require(codex.messages[3].text == "Terminé.", "Codex assistant reply")
        var codexStates = CodexChatDecoder()
        for (offset, record) in try codexExecOutputs().enumerated() { codexStates.consume(record, offset: UInt64(offset)) }
        try require(codexStates.messages.map(\.toolState) == [.running, .failed, .completed, .failed, .completed, .failed],
                    "Codex exec headers report running, non-zero exit codes, terminated scripts and empty output without erasing the command")
        try require(codexStates.messages[3].text == "make: *** No rule", "A shell command output keeps its body after the exit code header")
        try require(codexStates.messages[2].text == "touch done", "An empty tool output keeps the command visible")
        var codexChunks = CodexChatDecoder()
        let item = { (payload: [String: Any]) in try line(["type": "response_item", "payload": payload]) }
        let chunk = #"{"chunk_id":"a5871d","wall_time_seconds":0.1,"exit_code":1,"original_token_count":3,"output":"No such file"}"#
        for (offset, record) in [
            try item(["type": "custom_tool_call", "call_id": "j", "name": "exec", "input": "cat missing"]),
            try item(["type": "custom_tool_call_output", "call_id": "j", "output": [["type": "input_text", "text": "Script completed\nWall time 0.1 seconds\nOutput:\n"],
                                                                                     ["type": "input_text", "text": "Warning: truncated output\nTotal output lines: 1\n\n" + chunk]]]),
            try item(["type": "message", "role": "user", "id": "html", "content": [["type": "input_text", "text": "<div>hello</div>"]]]),
            try item(["type": "message", "role": "user", "id": "reply", "content": [["type": "input_text", "text": "<send_user_message_question_reply>Oui</send_user_message_question_reply>"]]])
        ].enumerated() { codexChunks.consume(record, offset: UInt64(offset)) }
        try require(codexChunks.messages.first?.toolState == .failed && codexChunks.messages.first?.text == "No such file",
                    "A JSON exec chunk reports its exit code and output")
        try require(codexChunks.messages.dropFirst().map(\.text) == ["<div>hello</div>", "Oui"], "Prompts made of a single element stay visible")
        print("PASS Codex rollout roles, tool calls, legacy shell output and injected context filtering")

        var copilot = CopilotChatDecoder()
        for (offset, line) in try copilotEvents().enumerated() { copilot.consume(line, offset: UInt64(offset)) }
        try require(copilot.messages.map(\.kind) == [.input, .tool, .assistant], "Copilot user, tool and reply; empty tool-request message skipped")
        try require(copilot.messages[1].title == "bash" && copilot.messages[1].toolState == .failed && copilot.messages[1].text == "1 test failed",
                    "Copilot failed tool execution reports its error")
        try require(copilot.messages[2].text == "Un test échoue.", "Copilot assistant reply")
        print("PASS Copilot events, tool executions and replies")
        try copilotModelOptions()

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("heka-claude-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("reader.jsonl")
        try Data().write(to: file)
        let reader = ChatJournalReader<ClaudeChatDecoder>()
        try append(user.dropLast(3), to: file)
        let partial = await reader.read(file)
        try require(partial.isEmpty, "A partial record must not become a truncated message")
        try append(user.suffix(3), to: file)
        let complete = await reader.read(file)
        try require(complete.first?.text == "Bonjour 👋", "Split UTF-8 JSON record is reconstructed")
        let unchanged = await reader.read(file)
        try require(unchanged == complete, "Reading an unchanged file emits no duplicate")
        try record("assistant", "replacement", "Replaced").write(to: file, options: .atomic)
        let replacement = await reader.read(file)
        try require(replacement.count == 1 && replacement.first?.text == "Replaced", "Atomic replacement resets reader offsets")
        var huge = Data(repeating: 65, count: 3_000_000); huge.append(10)
        huge.append(try record("assistant", "tail", "Tail survives eviction"))
        try huge.write(to: file, options: .atomic)
        let tail = await reader.read(file)
        try require(tail.count == 1 && tail.first?.text == "Tail survives eviction", "Bounded initial tail skips a partial/oversized record")
        let first = try record("assistant", "boundary", "Boundary first")
        let last = try record("assistant", "boundary-last", "Boundary last")
        var window = first
        window.append(Data(repeating: 120, count: 2_097_152 - first.count - last.count - 1)); window.append(10)
        window.append(last)
        var aligned = Data(repeating: 66, count: 4_096); aligned.append(10)
        aligned.append(window)
        try aligned.write(to: file, options: .atomic)
        let boundary = await ChatJournalReader<ClaudeChatDecoder>().read(file)
        try require(boundary.map(\.text) == ["Boundary first", "Boundary last"], "A tail window starting on a line boundary keeps its first record")
        let oversized = root.appendingPathComponent("oversized.jsonl")
        try item(["type": "custom_tool_call", "call_id": "big", "name": "exec", "input": "screenshot"]).write(to: oversized)
        let oversizedReader = ChatJournalReader<CodexChatDecoder>()
        let started = await oversizedReader.read(oversized)
        try require(started.first?.toolState == .running, "The tool call starts before its result")
        var result = Data(#"{"type":"response_item","payload":{"type":"custom_tool_call_output","call_id":"big","output":""#.utf8)
        result.append(Data(repeating: 65, count: 17_000_000))
        result.append(Data("\"}}\n".utf8))
        result.append(try item(["type": "message", "role": "assistant", "id": "after", "content": [["type": "output_text", "text": "Après"]]]))
        try append(result, to: oversized)
        let finished = await oversizedReader.read(oversized)
        try require(finished.first?.toolState == .completed && finished.last?.text == "Après",
                    "A tool result above the record limit still completes its call and later records are read")
        let long = root.appendingPathComponent("long.jsonl")
        try (0..<250).map { try record("assistant", "long-\($0)", "Message \($0)") }.reduce(Data(), +).write(to: long)
        let bounded = await ChatJournalReader<ClaudeChatDecoder>().read(long)
        try require(bounded.count == 200 && bounded.first?.text == "Message 50" && bounded.last?.text == "Message 249",
                    "A long journal keeps its 200 most recent messages")
        let late = root.appendingPathComponent("late.jsonl")
        var lateRecords = try record("assistant", "early", [["type": "tool_use", "id": "early-call", "name": "Bash", "input": ["command": "sleep 600"]]])
        for index in 0..<250 { lateRecords.append(try record("assistant", "filler-\(index)", "Filler \(index)")) }
        try lateRecords.write(to: late)
        let lateReader = ChatJournalReader<ClaudeChatDecoder>()
        _ = await lateReader.read(late)
        try append(try record("user", "early-result", [["type": "tool_result", "tool_use_id": "early-call", "content": "done"]], meta: true), to: late)
        let afterLate = await lateReader.read(late)
        try require(afterLate.last?.text == "Filler 249" && !afterLate.contains { $0.title == "Tool Result" },
                    "A result for a tool call trimmed from the history is not appended out of context")
        print("PASS incremental reads, partial UTF-8 records, replacement and bounded initial history")

        let guestRoot = URL(fileURLWithPath: EnvironmentPathGuard.canonical(root.path) ?? root.path).appendingPathComponent("guest", isDirectory: true)
        let guestHome = guestRoot.appendingPathComponent("home", isDirectory: true)
        let mac = guestRoot.appendingPathComponent("mac", isDirectory: true)
        try FileManager.default.createDirectory(at: guestHome, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mac, withIntermediateDirectories: true)
        let guestMap = EnvironmentPathMap(hostHome: guestHome.path)
        let secretJournal = mac.appendingPathComponent("secret.jsonl")
        try record("user", "secret", "Mac secret").write(to: secretJournal)
        let fifoJournal = guestHome.appendingPathComponent("fifo.jsonl")
        try require(mkfifo(fifoJournal.path, 0o600) == 0, "Create a FIFO journal")
        let linkedJournal = guestHome.appendingPathComponent("linked.jsonl")
        try FileManager.default.createSymbolicLink(at: linkedJournal, withDestinationURL: secretJournal)
        let ownJournal = guestHome.appendingPathComponent("own.jsonl")
        try record("user", "own", "Guest message").write(to: ownJournal)
        let guestReader = ChatJournalReader<ClaudeChatDecoder>(pathMap: guestMap)
        let fromFIFO = await guestReader.read(fifoJournal)
        let fromLink = await ChatJournalReader<ClaudeChatDecoder>(pathMap: guestMap).read(linkedJournal)
        let fromHome = await ChatJournalReader<ClaudeChatDecoder>(pathMap: guestMap).read(ownJournal)
        try require(fromFIFO.isEmpty && fromLink.isEmpty && fromHome.map(\.text) == ["Guest message"],
                    "A guest journal is read only as a regular file reached without links, and a FIFO never blocks")
        let readJournal = AgentJournal(source: .claude, url: linkedJournal, pathMap: guestMap).makeReader()
        let linkedRead = await readJournal(linkedJournal)
        try require(linkedRead.messages.isEmpty, "An environment's agent journal swapped for a link to the Mac reads nothing")
        let macRead = await AgentJournal(source: .claude, url: secretJournal).makeReader()(secretJournal)
        try require(macRead.messages.map(\.text) == ["Mac secret"], "This Mac's journals are read as before")
        print("PASS guest journals are read without blocking or following links")

        let log = root.appendingPathComponent("projects/-tmp-project/\(UUID().uuidString).jsonl")
        let transcript = SessionTranscript()
        let monitor = AgentJournalMonitor(transcript: transcript)
        monitor.attach(AgentJournal(source: .claude, url: log))
        try await eventually("A Claude journal attaches before its file exists") { transcript.source == .claude && transcript.messages.isEmpty }
        try FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        try user.write(to: log)
        try await eventually("A journal created after attaching is followed") { transcript.messages.count == 1 }
        try append(try record("assistant", "live", "Live without any PTY output"), to: log)
        try await eventually("Appended records update Chat") { transcript.messages.last?.text == "Live without any PTY output" }
        try append(try record("assistant", "again", "Second append"), to: log)
        try await eventually("The watch survives appends") { transcript.messages.last?.text == "Second append" }
        try record("assistant", "replaced", "Replaced").write(to: log, options: .atomic)
        try await eventually("An atomic replacement is followed") { transcript.messages.last?.text == "Replaced" }
        try append(try record("assistant", "after", "After replacement"), to: log)
        try await eventually("The watch follows the replacement file") { transcript.messages.last?.text == "After replacement" }
        monitor.suspend()
        try append(try record("assistant", "suspended", "While suspended"), to: log)
        try require(transcript.messages.last?.text == "After replacement", "A suspended journal keeps its messages")
        monitor.attach(AgentJournal(source: .claude, url: log))
        try require(transcript.messages.last?.text == "After replacement", "Reattaching keeps the chat until the journal is read")
        try await eventually("Reattaching reads what was appended while suspended") { transcript.messages.last?.text == "While suspended" }
        monitor.attach(nil)
        try require(transcript.source == .terminal, "Detaching the Claude journal returns to the terminal transcript")
        monitor.attach(AgentJournal(source: .claude, url: log))
        try await eventually("Reattaching after a detach reads the journal") { transcript.messages.last?.text == "While suspended" }
        monitor.attach(AgentJournal(source: .claude, url: log.deletingLastPathComponent().appendingPathComponent("\(UUID().uuidString).jsonl")))
        try require(transcript.messages.isEmpty, "Switching to another conversation clears the previous one at once")
        monitor.attach(nil)
        print("PASS Claude journal monitor follows creation, appends and replacement")

        let rollout = root.appendingPathComponent("rollout-2026-10-30T10-00-00-00000000-0000-0000-0000-000000000000.jsonl")
        let lines = try codexRollout()
        try lines.prefix(4).reduce(Data(), +).write(to: rollout)
        let codexTranscript = SessionTranscript()
        let journalMonitor = AgentJournalMonitor(transcript: codexTranscript)
        journalMonitor.attach(AgentJournal(source: .codex, url: rollout))
        try await eventually("Codex journal attaches") { codexTranscript.source == .codex && codexTranscript.messages.count == 1 }
        try append(lines.dropFirst(4).reduce(Data(), +), to: rollout)
        try await eventually("Codex journal follows appended records") { codexTranscript.messages.last?.text == "Terminé." }
        journalMonitor.attach(nil)
        try require(codexTranscript.source == .terminal, "Detaching the agent journal returns to the terminal transcript")
        print("PASS Codex journal monitor follows the live rollout and detaches")
    }
}

extension AgentOptionsReport {
    var choice: AgentOptionsReport { AgentOptionsReport(model: model, effort: effort) }
}

import Foundation

struct Failure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

@main
enum OpenCodeRuntimeTests {
    static let session = "ses_ddc24b1b6ffeaPe7uknKag90iO"
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("fixtures/runtime/opencode")

    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message: message) }
    }

    static func main() async throws {
        let live = try liveEvents()
        try mapsTurns(live)
        try mapsApprovals(live)
        try matchesHistory(live)
        try ignoresOtherSessions()
        try reconciles()
        try buildsReplies()
        try mapsQuestionForms()
        try parsesServerOutput()
        try mapsOptions()
        try OpenCodeRuntimePanelTests.run(fixtures: fixtures.appendingPathComponent("panels"))
        print("PASS OpenCode runtime")
    }

    static func mapsOptions() throws {
        let list: RuntimeJSON = ["data": [
            ["id": "kimi-k3", "modelID": "kimi-k3", "providerID": "ollama-cloud", "name": "Kimi K3", "enabled": true, "status": "active",
             "variants": [["id": "low"], ["id": "default"], ["id": "max"]]],
            ["id": "old", "modelID": "old", "providerID": "ollama-cloud", "name": "Old", "enabled": true, "status": "deprecated", "variants": []],
            ["id": "off", "modelID": "off", "providerID": "opencode", "name": "Off", "enabled": false, "status": "active", "variants": []],
            ["id": "free", "modelID": "free", "providerID": "opencode", "name": "Free", "enabled": true, "status": "beta", "variants": []]]]
        let models = OpenCodeRuntimeOptions.models(in: list, default: ["id": "free", "providerID": "opencode"])
        try require(models == [NativeAgentModel(id: "ollama-cloud/kimi-k3", name: "Kimi K3", efforts: ["low", "max"]),
                               NativeAgentModel(id: "opencode/free", name: "Free", isDefault: true)], "Enabled models keep their variants as efforts")
        try require(OpenCodeRuntimeOptions.reference(for: "ollama-cloud/kimi-k3", variant: "max") == ["providerID": "ollama-cloud", "id": "kimi-k3", "variant": "max"],
                    "A model reference carries the variant")
        try require(OpenCodeRuntimeOptions.reference(for: "nothing", variant: nil) == nil, "A model without a provider is refused")
        let selected: RuntimeJSON = ["id": "x", "providerID": "opencode", "variant": "default"]
        try require(OpenCodeRuntimeOptions.identifier(of: selected) == "opencode/x" && OpenCodeRuntimeOptions.variant(of: selected) == nil,
                    "The default variant reads as no effort")
        let commands: RuntimeJSON = ["data": [["name": "init", "description": "Create AGENTS.md"], ["name": "review"]]]
        let skills: RuntimeJSON = ["data": [["id": "skill_1", "name": "deploy", "description": "Deploy", "path": "/x", "content": ""],
                                            ["id": "skill_2", "name": "review", "description": "Clash", "path": "/y", "content": ""]]]
        let (listed, catalog) = OpenCodeRuntimeOptions.commands(commands, skills: skills)
        try require(Array(listed.map(\.name).prefix(3)) == ["init", "review", "deploy"] && catalog.commands == ["init", "review"] && catalog.skills == ["deploy": "skill_1"],
                    "Commands and skills are listed once, commands first")
        try require(listed.filter(\.opensPanel).map(\.name) == OpenCodeRuntimePanel.allCases.map(\.rawValue) && listed.last?.name == "compact",
                    "Heka's own panels and compact follow the server commands")
        let shadowed = OpenCodeRuntimeOptions.commands(["data": [["name": "skills"]]], skills: ["data": [["id": "s", "name": "usage"]]]).0
        try require(shadowed.filter { $0.name == "skills" || $0.name == "usage" }.allSatisfy { !$0.opensPanel } && shadowed.count == OpenCodeRuntimePanel.allCases.count + 1,
                    "A server command or skill keeps its name over a panel")
        print("PASS OpenCode runtime options")
    }

    static func liveEvents() throws -> [AgentRuntimeEvent] {
        let lines = try String(contentsOf: fixtures.appendingPathComponent("turn-events.sse"), encoding: .utf8).components(separatedBy: "\n")
        var mapper = OpenCodeRuntimeMapper(sessionID: session)
        return lines.compactMap(OpenCodeRuntimeServer.event(fromLine:)).flatMap { mapper.map($0) }
    }

    static func latest(_ events: [AgentRuntimeEvent]) -> [String: AgentRuntimeEvent] {
        var latest: [String: AgentRuntimeEvent] = [:]
        for event in events {
            switch event {
            case .userMessage(let id, _), .assistantText(let id, _), .reasoning(let id, _): latest[id] = event
            case .tool(let tool): latest[tool.id] = event
            default: break
            }
        }
        return latest
    }

    static func mapsTurns(_ events: [AgentRuntimeEvent]) throws {
        let starts = events.filter { if case .turnStarted = $0 { true } else { false } }
        let ends = events.compactMap { event -> AgentTurnOutcome? in
            if case .turnEnded(_, let outcome, _) = event { outcome } else { nil }
        }
        try require(starts.count == 5, "Five explicit turn starts, got \(starts.count)")
        try require(ends == [.completed, .completed, .completed, .interrupted, .completed], "Turn outcomes come from execution events: \(ends)")
        try require(events.first == .turnStarted(id: nil), "The turn starts before anything else")
        let user = events.first { if case .userMessage = $0 { true } else { false } }
        try require(user == .userMessage(id: "msg_223db6012001HOeZ4sW2J3YlP6",
                                          text: "Think briefly, then create an empty file named x using a shell command, then edit file x to contain hello using your edit tool. Then reply done."),
                    "The delivered prompt is a user message with the history ID")

        let state = latest(events)
        guard case .reasoning(_, let reasoning)? = state["msg_223db6097001yDCKuPt9tW2gAj#reasoning0"] else { throw Failure(message: "Reasoning accumulates") }
        try require(reasoning.hasPrefix("The user wants me to create an empty file named x"), "Reasoning carries the full text")
        let reasoningUpdates = events.filter { if case .reasoning("msg_223db6097001yDCKuPt9tW2gAj#reasoning0", _) = $0 { true } else { false } }
        try require(reasoningUpdates.count > 1, "Reasoning streams with the same ID")
        guard case .assistantText(_, let answer)? = state["msg_223dd9910001cdE9rn83vfjPHj#text0"] else { throw Failure(message: "Text after reasoning keeps its own ordinal") }
        try require(answer.contains("391"), "The final answer is accumulated: \(answer)")

        guard case .tool(let shell)? = state["call-09f6b092-dacf-4cdd-9d96-8b8b54d37f64"] else { throw Failure(message: "Shell tool is mapped") }
        try require(shell.name == "shell" && shell.summary == ": > x && ls -l x" && shell.state == .completed, "Shell tool completes: \(shell)")
        try require(shell.output?.contains(" x") == true, "Shell output is kept")
        guard case .tool(let edit)? = state["call-51a21e2c-1291-48d7-b553-a914f59f62fb"] else { throw Failure(message: "Edit tool is mapped") }
        try require(edit.state == .failed && edit.output?.contains("oldString must not be empty") == true && edit.summary == "x", "Failed tool keeps its error")
        guard case .tool(let interrupted)? = state["call-f610eb29-5fe1-436a-a824-03af85b8b984"] else { throw Failure(message: "Interrupted tool is mapped") }
        try require(interrupted.state == .failed, "Interrupted tool fails")
        let shellUpdates = events.filter { if case .tool(let tool) = $0 { tool.id == shell.id } else { false } }
        try require(shellUpdates.count == 3, "Tool upserts on start, call and result: \(shellUpdates.count)")
        let running = events.compactMap { event -> AgentRuntimeTool? in if case .tool(let tool) = event, tool.state == .running { tool } else { nil } }
        try require(running.allSatisfy { $0.detail?.contains("{") != true && !$0.summary.contains("{") }, "Running tools show no raw JSON: \(running)")
        let notices = events.compactMap { event -> String? in if case .notice(let text) = event { text } else { nil } }
        try require(!notices.contains("Step interrupted"), "An interrupt is reported once, by the turn end: \(notices)")
    }

    static func mapsApprovals(_ events: [AgentRuntimeEvent]) throws {
        let requested = events.compactMap { event -> AgentApproval? in
            if case .approvalRequested(let approval) = event { approval } else { nil }
        }
        let resolved = events.compactMap { event -> String? in
            if case .approvalResolved(let id) = event { id } else { nil }
        }
        try require(requested.count == 8, "Seven permissions and one question: \(requested.count)")
        try require(Set(requested.map(\.id)) == Set(resolved) && resolved.count == requested.count, "Every approval resolves once")

        let command = requested[0]
        try require(command.id == "per_223db721f001zXK6wX4aJ3wHKe" && command.kind == .command, "Shell asks are commands")
        try require(command.command == ": > x\nls -l x", "Command lists the parsed commands: \(command.command ?? "")")
        try require(command.toolCallID == "call-09f6b092-dacf-4cdd-9d96-8b8b54d37f64", "Approval links to its tool")
        try require(command.decisions == [.allowOnce, .allowForSession, .deny], "Permission decisions")

        guard let edit = requested.first(where: { $0.kind == .fileChange }) else { throw Failure(message: "Edit asks are file changes") }
        try require(edit.paths == ["x"] && edit.diff?.contains("+hello") == true, "File change carries paths and patch")

        guard let question = requested.first(where: { $0.kind == .question }) else { throw Failure(message: "Forms are questions") }
        try require(question.id == "frm_223dcd214001jrjYz90MczDGOX" && question.title == "Which colour do you prefer?"
                    && question.detail == "Colour preference" && question.choices == ["Red", "Blue"] && question.allowsFreeform
                    && question.decisions == [.cancel], "Question maps the single form field: \(question)")
        try require(question.toolCallID == "call-0a9e5210-6f01-45b7-aa74-79f6c99878de", "Question links to its tool")
        try require(question.detail(of: "Red") == "Choose red" && question.detail(of: "Blue") == "Choose blue" && !question.allowsSeveralChoices,
                    "Recorded question keeps its option descriptions")

        let generic = requested.first { $0.kind == .permission }
        try require(generic?.title.contains("question") == true, "Other actions are generic permissions")

        guard let interruptedIndex = events.firstIndex(of: .approvalRequested(requested.last { $0.id == "per_223ddf54f001LRremxB5mNbeuQ" }!)),
              let resolvedIndex = events.firstIndex(of: .approvalResolved(id: "per_223ddf54f001LRremxB5mNbeuQ")),
              let endIndex = events.firstIndex(of: .turnEnded(id: nil, outcome: .interrupted, error: nil)) else {
            throw Failure(message: "Interrupted turn keeps its pending ask")
        }
        try require(interruptedIndex < resolvedIndex && resolvedIndex < endIndex, "An ask cancelled by an interrupt resolves before the turn ends")
    }

    static func matchesHistory(_ live: [AgentRuntimeEvent]) throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("messages.json"))
        let messages = try RuntimeJSON(data: data)["data"]?.array ?? []
        var mapper = OpenCodeRuntimeMapper(sessionID: session)
        let history = mapper.history(messages)
        try require(!history.contains { if case .turnStarted = $0 { true } else { false } }, "History has no live turn events")
        let replayed = latest(history), streamed = latest(live)
        try require(replayed.count >= streamed.count, "History covers the streamed items")
        for (id, event) in streamed {
            guard let stored = replayed[id] else { throw Failure(message: "History is missing \(id)") }
            switch (event, stored) {
            case (.tool(let a), .tool(let b)):
                try require(a.state == b.state && a.name == b.name && a.summary == b.summary, "Tool \(id) matches history: \(a) vs \(b)")
            default:
                try require(event == stored, "Item \(id) matches history")
            }
        }
        let shell = messages.first { $0["type"]?.string == "system" }
        try require(shell != nil && !history.contains { if case .notice = $0 { true } else { false } }, "System notices are not replayed")

        let continued = mapper.map(.object(["type": "session.text.delta", "data": ["sessionID": .string(session),
                                            "assistantMessageID": "msg_223df3c31001bheJyZ7U787aAP", "ordinal": 0, "delta": " more"]]))
        guard case .assistantText(_, let text)? = continued.first else { throw Failure(message: "Deltas continue history text") }
        try require(text.hasSuffix(" more") && text.count > 5, "History seeds accumulated text")
    }

    static func ignoresOtherSessions() throws {
        var mapper = OpenCodeRuntimeMapper(sessionID: "ses_other")
        let lines = try String(contentsOf: fixtures.appendingPathComponent("turn-events.sse"), encoding: .utf8).components(separatedBy: "\n")
        let events = lines.compactMap(OpenCodeRuntimeServer.event(fromLine:)).flatMap { mapper.map($0) }
        try require(events.isEmpty, "Events of other sessions are ignored")
        var unstarted = OpenCodeRuntimeMapper()
        try require(unstarted.map(["type": "session.execution.started", "data": ["sessionID": "ses_x"]]).isEmpty, "No session, no events")
    }

    static func reconciles() throws {
        var mapper = OpenCodeRuntimeMapper(sessionID: session)
        try require(mapper.reconcile(running: true, outcome: nil, error: nil) == [.turnStarted(id: nil)], "A running session starts a turn")
        try require(mapper.reconcile(running: true, outcome: nil, error: nil).isEmpty, "Already in the turn")
        let permission: RuntimeJSON = ["id": "per_1", "sessionID": .string(session), "action": "shell", "resources": ["ls"], "save": ["ls *"]]
        let first = mapper.reconcile(permissions: [permission], forms: [])
        try require(first.count == 1 && mapper.pending["per_1"] == .permission(action: "shell", save: ["ls *"]), "Pending asks are recovered")
        try require(mapper.reconcile(permissions: [permission], forms: []).isEmpty, "Known asks are not repeated")
        let form: RuntimeJSON = ["id": "frm_1", "sessionID": .string(session), "title": "Questions", "fields": [
            ["key": "q0", "type": "string", "title": "Name", "description": "Your name?"],
            ["key": "q1", "type": "boolean", "title": "Sure", "description": "Sure?"],
            ["key": "q2", "type": "string", "hidden": true],
        ]]
        let recovered = mapper.reconcile(permissions: [], forms: [form])
        try require(recovered.first == .approvalResolved(id: "per_1"), "Vanished asks resolve")
        let ids = recovered.compactMap { event -> String? in if case .approvalRequested(let approval) = event { approval.id } else { nil } }
        try require(ids == ["frm_1#q0", "frm_1#q1"], "Multi-field forms ask one question per visible field: \(ids)")
        guard case .form(_, let name)? = mapper.takePending("frm_1#q0") else { throw Failure(message: "Form fields are pending") }
        try require(mapper.answer("frm_1", field: name, with: name.value(for: "Ada")) == nil, "Waits for every field")
        try require(mapper.reconcile(permissions: [], forms: [form]).isEmpty, "Answered fields are not asked again")
        guard case .form(_, let sure)? = mapper.takePending("frm_1#q1") else { throw Failure(message: "Second field is pending") }
        try require(mapper.answer("frm_1", field: sure, with: sure.value(for: "Yes")) == ["q0": "Ada", "q1": true], "Collects all answers")
        let ended = mapper.reconcile(running: false, outcome: "failed", error: "boom")
        try require(ended == [.turnEnded(id: nil, outcome: .failed, error: "boom")], "An idle session ends the turn with its outcome")
        try require(mapper.reconcile(running: false, outcome: nil, error: nil) == [.idle], "A reconnect confirms that no turn runs")

        var forms = OpenCodeRuntimeMapper(sessionID: session)
        _ = forms.reconcile(permissions: [], forms: [form])
        guard case .form(_, let first)? = forms.takePending("frm_1#q0") else { throw Failure(message: "Form fields are pending") }
        _ = forms.answer("frm_1", field: first, with: "Ada")
        guard case .form(_, let second)? = forms.takePending("frm_1#q1") else { throw Failure(message: "Form fields are pending") }
        let complete = forms.answer("frm_1", field: second, with: true) ?? [:]
        forms.withdrawAnswer("frm_1", field: second, from: complete)
        forms.restorePending("frm_1#q1", .form(id: "frm_1", field: second))
        try require(forms.pending["frm_1#q1"] != nil, "The failed field is asked again")
        _ = forms.takePending("frm_1#q1")
        try require(forms.answer("frm_1", field: second, with: false) == ["q0": "Ada", "q1": false], "A failed reply keeps earlier answers and drops its own")
        try require(OpenCodeRuntimeMapper.summary(name: "webfetch", input: ["format": "markdown", "address": "https://a"]) == "https://a",
                    "Unknown tools show their first argument")
    }

    static func buildsReplies() throws {
        try require(OpenCodeRuntimeApprovals.permissionReply(for: .decision(.allowOnce)) == ["decision": "once"], "Allow once")
        try require(OpenCodeRuntimeApprovals.permissionReply(for: .decision(.allowForSession)) == ["decision": "once"], "Session approval replies once after adding a session rule")
        try require(OpenCodeRuntimeApprovals.permissionReply(for: .decision(.deny)) == ["decision": "reject"], "Deny")
        try require(OpenCodeRuntimeApprovals.permissionReply(for: .answer("use rg")) == ["decision": "reject", "message": "use rg"], "Feedback rejects with a message")
        let rules = OpenCodeRuntimeApprovals.sessionRules(adding: "shell", save: ["ls *"], to: [["action": "shell", "resource": "*", "effect": "ask"]])
        try require(rules == [["action": "shell", "resource": "*", "effect": "ask"], ["action": "shell", "resource": "ls *", "effect": "allow"]],
                    "Session approval appends allow rules after the ask rule")
        let field = OpenCodeRuntimeFormField(key: "k", kind: .multiselect, options: [.init(value: "a", label: "Alpha"), .init(value: "b", label: "Beta")])
        try require(field.value(for: "Alpha\nBeta") == ["a", "b"], "Multiselect answers map one label per line to values")
        let commas = OpenCodeRuntimeFormField(key: "k", kind: .multiselect, options: [.init(value: "Red, warm", label: "Red, warm")])
        try require(commas.value(for: "Red, warm\nTeal") == ["Red, warm", "Teal"], "Labels with commas and custom answers stay whole")
        let colors = OpenCodeRuntimeFormField(key: "k", kind: .multiselect, options: [.init(value: "a", label: "Alpha"), .init(value: "b", label: "Beta")])
        try require(colors.value(for: "Alpha, Beta") == ["a", "b"], "A paired device that types the choices separated by commas still picks them")
        try require(colors.value(for: "Alpha, Gamma") == ["Alpha, Gamma"], "A comma list with an unknown part stays one custom answer")
        try require(colors.value(for: "Beta\nfirst line\n second line ") == ["b", "first line second line"],
                    "A custom answer typed on several lines is one value")
        try require(OpenCodeRuntimeFormField(key: "k", kind: .string, options: [.init(value: "r", label: "Red")]).value(for: "Red") == "r", "Choices answer with their value")
        try require(OpenCodeRuntimeFormField(key: "k", kind: .integer).value(for: "42") == 42, "Numbers are numbers")
        try require(OpenCodeRuntimeFormField(key: "k", kind: .boolean).value(for: "no") == false, "Booleans parse")
        try require(OpenCodeRuntime.model("opencode/deepseek-v4.1-flash-free") == ["providerID": "opencode", "id": "deepseek-v4.1-flash-free"], "Models are provider/model")
        try require(OpenCodeRuntime.model("openrouter/anthropic/claude") == ["providerID": "openrouter", "id": "anthropic/claude"], "Model IDs can contain slashes")
        try require(OpenCodeRuntime.model("sonnet") == nil && OpenCodeRuntime.model(nil) == nil, "Bare names keep the default model")
        let rulesPolicy = OpenCodeRuntimeApprovalPolicy.askBeforeCommandsAndEdits.rules
        try require(rulesPolicy == [["action": "shell", "resource": "*", "effect": "ask"], ["action": "edit", "resource": "*", "effect": "ask"]], "Ask policy")
        try require(OpenCodeRuntimeApprovalPolicy.openCodeDefaults.rules == nil, "Default policy keeps OpenCode's rules")
        try require(OpenCodeRuntimeApprovalPolicy.openCodeDefaults.rules(skippingPermissions: true) == [["action": "*", "resource": "*", "effect": "allow"]],
                    "Skipping permissions allows every action")
    }

    static func mapsQuestionForms() throws {
        let form: RuntimeJSON = ["id": "frm_q", "sessionID": .string(session), "title": "Questions",
                                 "metadata": ["kind": "question", "tool": ["messageID": "msg_1", "id": "call_q"]], "fields": [
            ["key": "q0", "title": "Stack", "description": "Which stack?", "type": "string", "custom": true,
             "options": [["value": "Swift", "label": "Swift", "description": "Native"], ["value": "Web", "label": "Web", "description": ""]]],
            ["key": "q1", "title": "Checks", "description": "Which checks?", "type": "multiselect", "custom": true,
             "options": [["value": "Lint", "label": "Lint", "description": "Run the linter"], ["value": "Tests, unit", "label": "Tests, unit"]]],
        ]]
        let approvals = OpenCodeRuntimeApprovals.form(form).map(\.0)
        try require(approvals.map(\.id) == ["frm_q#q0", "frm_q#q1"], "Each question of the tool is a card: \(approvals.map(\.id))")
        let single = approvals[0], multiple = approvals[1]
        try require(single.title == "Which stack?" && single.detail == "Stack" && single.choices == ["Swift", "Web"]
                    && !single.allowsSeveralChoices && single.toolCallID == "call_q", "Single choice question: \(single)")
        try require(single.detail(of: "Swift") == "Native" && single.detail(of: "Web") == nil, "Option descriptions are kept, empty ones dropped")
        try require(multiple.allowsSeveralChoices && multiple.allowsFreeform && multiple.detail(of: "Lint") == "Run the linter",
                    "Multiselect fields allow several choices: \(multiple)")
        try require(multiple.accepts(.answer("Lint\nTests, unit")) && single.accepts(.answer("Swift")), "Offered choices are accepted")
        try require(single.accepts(.decision(.cancel)) && !single.accepts(.decision(.allowOnce)), "Questions can only be dismissed")
        let strict = AgentApproval(id: "s", kind: .question, title: "?", choices: ["A", "B"], isMultipleChoice: true)
        try require(strict.accepts(.answer("A\nB")) && !strict.accepts(.answer("A\nC")) && !strict.accepts(.answer("\n")),
                    "Without a custom answer, every line must be an offered choice")
        try require(strict.accepts(.answer("A, B")) && !strict.accepts(.answer("A, C")),
                    "Choices separated by commas from an older paired device are accepted")
        try require(!AgentApproval(id: "o", kind: .question, title: "?", choices: ["A", "B"]).accepts(.answer("A\nB")),
                    "Single choice questions take one choice")
        try require(AgentApproval.answer(picking: ["Lint"], adding: "Perf\n and\n\nsize ") == "Lint\nPerf and size"
                    && AgentApproval.answer(picking: ["Lint", "Tests, unit"], adding: "  Perf  ") == "Lint\nTests, unit\nPerf"
                    && AgentApproval.answer(picking: [], adding: " ") == "", "Picked choices and the custom answer are one per line")
        var mapper = OpenCodeRuntimeMapper(sessionID: session)
        _ = mapper.reconcile(permissions: [], forms: [form])
        guard case .form(_, let first)? = mapper.takePending("frm_q#q0") else { throw Failure(message: "First question is pending") }
        try require(mapper.answer("frm_q", field: first, with: first.value(for: "Swift")) == nil, "The form waits for its other question")
        guard case .form(_, let second)? = mapper.takePending("frm_q#q1") else { throw Failure(message: "Second question is pending") }
        let reply = mapper.answer("frm_q", field: second, with: second.value(for: AgentApproval.answer(picking: ["Lint", "Tests, unit"], adding: "Perf")))
        try require(reply == ["q0": "Swift", "q1": ["Lint", "Tests, unit", "Perf"]], "The form reply answers every question: \(String(describing: reply))")
        let wire = try JSONDecoder().decode(AgentApproval.self, from: JSONEncoder().encode(multiple))
        try require(wire == multiple, "Choice details and multiple selection survive the remote protocol")
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(multiple)) as? [String: Any] ?? [:]
        legacy["choiceDetails"] = nil
        legacy["isMultipleChoice"] = nil
        let older = try JSONDecoder().decode(AgentApproval.self, from: JSONSerialization.data(withJSONObject: legacy))
        try require(!older.allowsSeveralChoices && older.choiceDetails == nil, "Approvals from a Mac without these fields still decode")
    }

    static func parsesServerOutput() throws {
        try require(OpenCodeRuntimeServer.address(in: "server listening on http://127.0.0.1:53814\nserver password x")?.absoluteString == "http://127.0.0.1:53814", "Listening address")
        try require(OpenCodeRuntimeServer.address(in: "opencode server listening on http://127.0.0.1:4096\n")?.port == 4096, "Listening address of older servers")
        try require(OpenCodeRuntimeServer.address(in: "starting") == nil, "No address yet")
        try require(OpenCodeRuntimeServer.event(fromLine: ": heartbeat") == nil && OpenCodeRuntimeServer.event(fromLine: "") == nil, "Comments are skipped")
        try require(OpenCodeRuntimeServer.event(fromLine: #"data: {"type":"server.connected","data":{}}"#)?["type"] == "server.connected", "Data lines parse")
        try require(OpenCodeRuntimeServer.isSupported("2.4.2") && OpenCodeRuntimeServer.isSupported("10.0.0") && !OpenCodeRuntimeServer.isSupported("1.14.3")
                    && !OpenCodeRuntimeServer.isSupported("dev"), "Version gate")
        let url = URL(string: "http://127.0.0.1:1/session")!
        let html = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/html"])!
        do {
            try OpenCodeRuntimeServer.validate(html, expecting: "json", version: "1.2.0")
            throw Failure(message: "HTML must be refused")
        } catch let error as AgentRuntimeError {
            guard case .unsupportedVersion(let detail) = error else { throw Failure(message: "HTML is an unsupported version") }
            try require(detail.contains("1.2.0"), "The message names the version")
        }
        let json = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json; charset=utf-8"])!
        try OpenCodeRuntimeServer.validate(json, expecting: "json", version: "2.4.2")
        let endpoint = OpenCodeRuntimeServer.Endpoint(url: URL(string: "http://127.0.0.1:9")!, password: "pw", version: "2.4.2", isShared: false)
        let request = OpenCodeRuntimeServer.request("GET", path: "/api/session/ses_1/message",
                                                    query: [URLQueryItem(name: "order", value: "asc")], endpoint: endpoint)
        try require(request.url?.absoluteString == "http://127.0.0.1:9/api/session/ses_1/message?order=asc", "Request URL: \(request.url?.absoluteString ?? "")")
        try require(request.value(forHTTPHeaderField: "Authorization") == "Basic " + Data("opencode:pw".utf8).base64EncodedString(), "Basic auth")
    }
}

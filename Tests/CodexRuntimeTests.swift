import Foundation
import os

@main struct CodexRuntimeTests {
    static let fixtures = "Tests/fixtures/runtime/codex"

    static func require(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !value() { throw NSError(domain: message, code: 1) }
    }

    static func main() async throws {
        try webSocketCodec()
        try await simpleTurn()
        try await failedModelTurn()
        try await approvalAndInterrupt()
        try resumedHistory()
        try await approvalRoundTrip()
        try otherApprovals()
        try deltasAndHelpers()
        try optionsAndSkills()
        try await modes()
        try panelMappings()
        try panelPlans()
        print("PASS Codex runtime")
    }

    static func modes() async throws {
        let workspace = CodexRuntimeOptions.modes(current: .workspace)
        try require(workspace.map(\.id) == ["readOnly", "workspace"] && workspace.allSatisfy { !$0.systemImage.isEmpty && !$0.summary.isEmpty },
                    "Full access is only offered to a session that started in it")
        try require(CodexRuntimeOptions.modes(current: .fullAccess).map(\.id) == ["readOnly", "workspace", "fullAccess"], "A full-access session lists its mode")
        let input: RuntimeJSON = [["type": "text", "text": "hi", "text_elements": []]]
        let plain = CodexRuntime.turnParams(threadID: "t", input: input, model: "m", effort: "low", permissions: nil)
        try require(plain["approvalPolicy"] == nil && plain["sandboxPolicy"] == nil && plain["model"] == "m" && plain["effort"] == "low", "Without a mode change the turn keeps the thread's permissions")
        let readOnly = CodexRuntime.turnParams(threadID: "t", input: input, model: nil, effort: nil, permissions: .readOnly)
        try require(readOnly["approvalPolicy"] == "on-request" && readOnly["sandboxPolicy"] == ["type": "readOnly", "networkAccess": false], "A read-only turn sends its policy")
        let workspaceTurn = CodexRuntime.turnParams(threadID: "t", input: input, model: nil, effort: nil, permissions: .workspace)
        try require(workspaceTurn["sandboxPolicy"]?["type"] == "workspaceWrite" && workspaceTurn["threadId"] == "t", "A workspace turn sends its policy")
        let runtime = CodexRuntime()
        do {
            try await runtime.setMode("readOnly")
            throw NSError(domain: "A mode was set before the session started", code: 1)
        } catch AgentRuntimeError.notStarted {
        }
    }

    static func optionsAndSkills() throws {
        let page: RuntimeJSON = ["data": [
            ["id": "gpt-6.1-terra", "model": "gpt-6.1-terra", "displayName": "GPT-6.1 Terra", "hidden": false, "isDefault": true,
             "supportedReasoningEfforts": [["reasoningEffort": "low", "description": ""], ["reasoningEffort": "ultra", "description": ""]],
             "defaultReasoningEffort": "low"],
            ["id": "hidden", "model": "hidden", "displayName": "Hidden", "hidden": true, "supportedReasoningEfforts": [], "isDefault": false]],
            "nextCursor": nil]
        let models = CodexRuntimeOptions.models(in: page)
        try require(models == [NativeAgentModel(id: "gpt-6.1-terra", name: "GPT-6.1 Terra", efforts: ["low", "ultra"], defaultEffort: "low", isDefault: true)],
                    "model/list rows map to models with their efforts, hidden ones are left out")
        let list: RuntimeJSON = ["data": [["cwd": "/tmp", "errors": [], "skills": [
            ["name": "deploy", "description": "Deploy the app", "path": "/tmp/.codex/skills/deploy/SKILL.md", "scope": "repo", "enabled": true],
            ["name": "off", "description": "Disabled", "path": "/x", "scope": "user", "enabled": false],
            ["name": "deploy", "description": "Twice", "path": "/y", "scope": "user", "enabled": true]]]]]
        let skills = CodexRuntimeOptions.skills(in: list)
        try require(skills == [CodexRuntimeSkill(name: "deploy", path: "/tmp/.codex/skills/deploy/SKILL.md", summary: "Deploy the app")],
                    "Enabled skills are listed once")
        let input = CodexRuntimeOptions.input(for: "/deploy staging", skills: skills)
        try require(input == [["type": "text", "text": "$deploy staging", "text_elements": []],
                              ["type": "skill", "name": "deploy", "path": "/tmp/.codex/skills/deploy/SKILL.md"]], "A skill command attaches the skill")
        try require(CodexRuntimeOptions.input(for: "/unknown x", skills: skills) == [["type": "text", "text": "/unknown x", "text_elements": []]],
                    "Other text is sent as typed")
        try require(RuntimeSlashInvocation("  /deploy  a b ") == nil ? false : RuntimeSlashInvocation("  /deploy  a b ")?.arguments == "a b", "Arguments are trimmed")
        try require(RuntimeSlashInvocation("hello /deploy") == nil && RuntimeSlashInvocation("/") == nil, "Only a leading command is an invocation")
    }

    static func panelFixture() throws -> RuntimeJSON {
        try RuntimeJSON(data: Data(contentsOf: URL(fileURLWithPath: "\(fixtures)/panels.json")))
    }

    static func panelMappings() throws {
        let fixture = try panelFixture()
        let commands = CodexRuntimePanels.commands(skills: [CodexRuntimeSkill(name: "review", path: "/x", summary: ""), CodexRuntimeSkill(name: "deploy", path: "/y", summary: "Deploy")])
        try require(commands.filter(\.opensPanel).map(\.name) == CodexRuntimePanelKind.allCases.map(\.rawValue), "Every panel command is listed and marked")
        try require(commands.contains { $0.name == "compact" && !$0.opensPanel } && commands.filter { $0.name == "review" }.count == 1
                    && commands.last == NativeAgentCommand(name: "deploy", summary: "Deploy"), "Skills follow the built-in commands without shadowing them")
        try require(CodexRuntimePanelKind(command: "approvals") == .permissions && CodexRuntimePanelKind(command: "debug-config") == .debugConfig
                    && CodexRuntimePanelKind(command: "deploy") == nil, "Commands resolve to panels")

        let skills = CodexRuntimePanels.skills(fixture["skills"]!)
        try require(skills.id == "skills" && skills.isSearchable && skills.actions.map(\.id) == ["reload"], "The skills panel can reload")
        try require(skills.sections.map(\.id) == ["user", "system", "errors"], "Skills are grouped by scope, errors last")
        let user = skills.sections[0].items
        try require(user.map(\.title) == ["asc-ad-hoc-distribution", "asc-analytics-reports"] && user.map(\.state) == [.on, .off]
                    && user.allSatisfy { $0.primaryAction == "toggle" && $0.id.hasSuffix("SKILL.md") }, "Skills toggle by path")
        try require(user[0].actions.map(\.id) == ["use"] && user[1].actions.isEmpty, "Only enabled skills can be used")
        try require(skills.sections[2].items.first?.state == .failed, "Skill errors are listed")

        let mcp = CodexRuntimePanels.mcp(fixture["mcp"]!["servers"]!.array!, configured: fixture["mcp"]!["config"])
        let servers = mcp.sections.first?.items ?? []
        try require(servers.map(\.id) == ["codex_apps", "dummy", "docs", "off"], "Listed servers come first, then configured ones")
        try require(servers[0].state == nil && servers[0].primaryAction == nil && servers[0].subtitle?.contains("3") == true
                    && servers[0].detail?.contains("chatgpt_space.create_page") == true, "Built-in servers show their tools without a toggle")
        try require(servers[1].state == .on && servers[1].primaryAction == "toggle" && servers[1].detail?.contains("timed out") == true,
                    "Configured servers toggle and show their errors")
        try require(servers[2].actions.map(\.id) == ["login"] && servers[3].state == .off, "Servers that need a sign-in offer it, disabled ones are off")

        let options = NativeAgentOptions(models: [NativeAgentModel(id: "a", name: "A", efforts: ["low", "high"], defaultEffort: "low", isDefault: true),
                                                  NativeAgentModel(id: "b", name: "B")], model: "a", effort: "high")
        let model = CodexRuntimePanels.model(options)
        try require(model.sections.map { $0.items.map(\.id) } == [["model:a", "model:b"], ["effort:low", "effort:high"]]
                    && model.sections.map { $0.items.map(\.state) } == [[.selected, .unselected], [.unselected, .selected]], "Models and efforts are single choices")

        let permissions = CodexRuntimePanels.permissions(.workspace)
        try require(permissions.sections[0].items.map(\.state) == [.unselected, .selected, .disabled]
                    && permissions.sections[0].items.last?.primaryAction == nil, "Full access can’t be chosen from the panel")
        try require(CodexRuntimePanels.permissions(.fullAccess).sections[0].items.map(\.state) == [.unselected, .unselected, .selected], "A full-access session shows it")

        let review = CodexRuntimePanels.review()
        try require(review.sections[0].items.map(\.id) == ["uncommittedChanges", "baseBranch", "commit", "custom"]
                    && review.sections[0].items.dropFirst().allSatisfy { $0.actions.first?.input != nil }, "Review targets that need text ask for it")

        let rename = CodexRuntimePanels.rename(["name": "Old", "preview": "hello"], suggestion: "")
        try require(rename.sections[0].items[0].title == "Old" && rename.actions.first?.input?.initial == "Old", "Rename starts from the current name")
        try require(CodexRuntimePanels.rename(nil, suggestion: "New").actions.first?.input?.initial == "New", "Arguments prefill the new name")

        let goal = CodexRuntimePanels.goal(fixture["goal"]!["goal"])
        try require(goal.sections[0].items[0].title == "Ship the panels" && goal.sections[0].items[0].actions.map(\.id) == ["pause", "clear"]
                    && goal.sections[0].items[0].actions.last?.confirmation != nil, "An active goal can be paused or cleared")
        let noGoal = CodexRuntimePanels.goal(.null)
        try require(noGoal.sections.isEmpty && noGoal.message != nil && noGoal.actions.map(\.id) == ["set"], "Without a goal the panel offers to set one")

        let status = CodexRuntimePanels.status(CodexRuntimeStatus(threadID: "t1", directory: "/tmp/project", model: "gpt", effort: "high",
                                                                   permissions: .workspace, tokenUsage: fixture["tokenUsage"],
                                                                   planType: "plus", rateLimits: fixture["rateLimits"]))
        try require(status.sections.map(\.id) == ["session", "context", "limits-codex"], "Status shows the session, context and limits")
        try require(status.sections[1].items.last?.subtitle?.hasPrefix("94") == true, "The context window shows what is left")
        try require(status.sections[2].items.first?.title == "Weekly Limit" && status.sections[2].items.first?.subtitle?.hasPrefix("0") == true && status.sections[2].items.first?.subtitle?.contains("used") == true,
                    "Limits show their window and use")
        try require(!String(decoding: try JSONEncoder().encode(status), as: UTF8.self).contains("@"), "Status never shows the account email")

        let usage = CodexRuntimePanels.usage(rateLimits: fixture["rateLimits"], usage: fixture["usage"])
        try require(usage.sections.map(\.id) == ["limits-codex", "resets", "activity"] && usage.sections[2].items.count == 4, "Usage shows limits and activity")

        let experimental = CodexRuntimePanels.experimental(fixture["experimental"]!["data"]!.array!)
        try require(experimental.sections[0].items.map(\.id) == ["analytics_plan_history", "login_shell_package_path"]
                    && experimental.sections[0].items.allSatisfy { $0.primaryAction == "toggle" }, "Only beta features are listed")

        let plugins = CodexRuntimePanels.plugins(fixture["plugins"]!)
        try require(plugins.sections.flatMap(\.items).map(\.state) == [nil, .disabled] && plugins.sections.flatMap(\.items).allSatisfy { $0.primaryAction == nil }
                    && plugins.sections.first?.title == "OpenAI Curated Remote", "Installed plugins are listed by marketplace, read-only")

        let apps = CodexRuntimePanels.apps([["id": "a", "name": "A", "isAccessible": true, "isEnabled": false, "pluginDisplayNames": ["P"]],
                                            ["id": "b", "name": "B", "isAccessible": false, "isEnabled": true]])
        try require(apps.sections.flatMap(\.items).map(\.id) == ["a"] && apps.sections[0].items[0].state == .off
                    && apps.sections[0].items[0].badges == ["P"], "Only connected apps are listed")

        let hooks = CodexRuntimePanels.hooks(fixture["hooks"]!)
        try require(hooks.sections.map(\.id) == ["preToolUse", "permissionRequest"] && hooks.sections.flatMap(\.items).allSatisfy { $0.primaryAction == nil }
                    && hooks.sections[0].items[0].title.hasPrefix("notify-hook") && hooks.sections[0].items[0].badges == ["user", "trusted"], "Hooks are read-only")

        let layers = CodexRuntimePanels.debugConfig(fixture["configLayers"]!)
        try require(layers.isMonospaced && layers.message?.contains("user: /Users/me/.codex/config.toml") == true
                    && layers.message?.contains("system: /etc/codex/config.toml") == true, "Config layers are listed as text")
    }

    static func panelPlans() throws {
        let fixture = try panelFixture()
        let skills = CodexRuntimePanels.skills(fixture["skills"]!)
        let on = skills.sections[0].items[0], off = skills.sections[0].items[1]
        func plan(_ panel: AgentPanel, _ item: String?, _ action: String, _ input: String? = nil) throws -> CodexRuntimePanelPlan {
            try CodexRuntimePanelPlan.plan(for: AgentPanelRequest(panelID: panel.id, itemID: item, actionID: action, input: input), in: panel, threadID: "t1")
        }
        func fails(_ body: () throws -> CodexRuntimePanelPlan) -> Bool { (try? body()) == nil }

        try require(try plan(skills, on.id, "toggle") == CodexRuntimePanelPlan(calls: [CodexRuntimePanelCall(method: "skills/config/write", params: ["path": .string(on.id), "enabled": false])], change: .reload),
                    "Turning a skill off writes its config")
        try require(try plan(skills, off.id, "toggle").calls.first?.params["enabled"] == true, "Turning a skill on writes its config")
        try require(try plan(skills, on.id, "use").next == .prompt("/asc-ad-hoc-distribution"), "Using a skill sends its command")
        try require(try plan(skills, nil, "reload") == CodexRuntimePanelPlan(change: .reload), "Reload rescans the skills")
        try require(fails { try plan(skills, "missing", "toggle") }, "Unknown items are refused")

        let mcp = CodexRuntimePanels.mcp(fixture["mcp"]!["servers"]!.array!, configured: fixture["mcp"]!["config"])
        try require(try plan(mcp, "dummy", "toggle").calls == [
            CodexRuntimePanelCall(method: "config/value/write", params: ["keyPath": "mcp_servers.dummy.enabled", "value": false, "mergeStrategy": "upsert"]),
            CodexRuntimePanelCall(method: "config/mcpServer/reload", params: [:])], "Toggling a server writes its config and reloads")
        try require(try plan(mcp, "docs", "login") == CodexRuntimePanelPlan(calls: [CodexRuntimePanelCall(method: "mcpServer/oauth/login", params: ["name": "docs", "threadId": "t1"])], next: .authorize),
                    "Sign in starts the OAuth flow")
        try require(try plan(mcp, nil, "reload").calls.map(\.method) == ["config/mcpServer/reload"], "Reload restarts the servers")

        let options = NativeAgentOptions(models: [NativeAgentModel(id: "a", name: "A", efforts: ["low"])], model: "a")
        let model = CodexRuntimePanels.model(options)
        try require(try plan(model, "model:a", "select").change == .model("a") && plan(model, "effort:low", "select").change == .effort("low"), "Choices change the options")

        let permissions = CodexRuntimePanels.permissions(.workspace)
        try require(try plan(permissions, "readOnly", "select").change == .permissions(.readOnly), "A safer preset can be chosen")
        try require(fails { try plan(permissions, "fullAccess", "select") }, "Full access is refused")

        let review = CodexRuntimePanels.review()
        try require(try plan(review, "uncommittedChanges", "start") == CodexRuntimePanelPlan(calls: [CodexRuntimePanelCall(method: "review/start", params: [
            "threadId": "t1", "target": ["type": "uncommittedChanges"], "delivery": "inline"])], next: .close(nil)), "A review starts inline and closes the panel")
        try require(try plan(review, "baseBranch", "start", " main ").calls.first?.params["target"] == ["type": "baseBranch", "branch": "main"], "The base branch is trimmed")
        try require(fails { try plan(review, "commit", "start", "  ") }, "An empty commit is refused")

        let rename = CodexRuntimePanels.rename(nil, suggestion: "")
        let renamed = try plan(rename, nil, "rename", "New name")
        try require(renamed.calls == [CodexRuntimePanelCall(method: "thread/name/set", params: ["threadId": "t1", "name": "New name"])]
                    && renamed.next != .refresh, "Renaming sets the name and closes")

        let goal = CodexRuntimePanels.goal(fixture["goal"]!["goal"])
        try require(try plan(goal, nil, "set", "Do it").calls.first?.params == ["threadId": "t1", "objective": "Do it", "status": "active"], "Setting a goal activates it")
        try require(try plan(goal, "goal", "pause").calls.first?.params["status"] == "paused" && plan(goal, "goal", "clear").calls.first?.method == "thread/goal/clear",
                    "Goals pause and clear")

        let experimental = CodexRuntimePanels.experimental(fixture["experimental"]!["data"]!.array!)
        try require(try plan(experimental, "analytics_plan_history", "toggle").calls == [
            CodexRuntimePanelCall(method: "config/value/write", params: ["keyPath": "features.analytics_plan_history", "value": true, "mergeStrategy": "upsert"]),
            CodexRuntimePanelCall(method: "experimentalFeature/enablement/set", params: ["enablement": ["analytics_plan_history": true]])],
                    "Experimental features are saved and applied")
        let plugins = CodexRuntimePanels.plugins(fixture["plugins"]!)
        try require(fails { try plan(plugins, "openai-templates@openai-curated-remote", "toggle") }, "Plugins are read-only")
        let apps = CodexRuntimePanels.apps([["id": "a", "name": "A", "isAccessible": true, "isEnabled": true]])
        try require(try plan(apps, "a", "toggle").calls.first?.params == ["keyPath": "apps.a.enabled", "value": false, "mergeStrategy": "upsert"], "Apps toggle in the config")
        let hooks = CodexRuntimePanels.hooks(fixture["hooks"]!)
        try require(fails { try plan(hooks, hooks.sections[0].items[0].id, "toggle") } && plan(hooks, nil, "reload").change == .reload, "Hooks are read-only")

        try require(CodexRuntimePermissions(sandbox: "read-only") == .readOnly && CodexRuntimePermissions(sandbox: "danger-full-access").approvalPolicy == "never"
                    && CodexRuntimePermissions.workspace.sandboxPolicy["type"] == "workspaceWrite", "Presets map to the sandbox policies")
    }

    static func lines(_ name: String) throws -> [Data] {
        let text = try String(contentsOfFile: "\(fixtures)/\(name)", encoding: .utf8)
        return text.split(separator: "\n").map { Data($0.utf8) }
    }

    static func replay(_ name: String, into mapper: inout CodexRuntimeMapper) async throws -> [AgentRuntimeEvent] {
        let rpc = RuntimeRPC(framing: .lines, versionField: false) { _ in }
        for frame in try lines(name) { await rpc.receive(frame) }
        await rpc.close(AgentRuntimeError.exited(nil))
        var events: [AgentRuntimeEvent] = []
        for await message in rpc.incoming { events += mapper.map(message) }
        return events
    }

    static func webSocketCodec() throws {
        let handshake = String(decoding: CodexRuntimeWebSocketCodec.handshake(key: "abc"), as: UTF8.self)
        try require(handshake.hasPrefix("GET / HTTP/1.1\r\n") && handshake.contains("Sec-WebSocket-Key: abc\r\n") && handshake.hasSuffix("\r\n\r\n"),
                    "The handshake is a WebSocket upgrade request")

        var codec = CodexRuntimeWebSocketCodec()
        let response = Data("HTTP/1.1 101 Switching Protocols\r\nupgrade: websocket\r\n\r\n".utf8)
        let first = Data(#"{"a":1}"#.utf8), large = Data(repeating: 0x61, count: 70_000)
        let frames = CodexRuntimeWebSocketCodec.encode(opcode: 0x1, payload: first) + CodexRuntimeWebSocketCodec.encode(opcode: 0x9, payload: Data([1]))
            + CodexRuntimeWebSocketCodec.encode(opcode: 0x1, payload: large)
        let stream = response + frames
        var decoded: [CodexRuntimeWebSocketCodec.Frame] = []
        for index in stride(from: 0, to: stream.count, by: 7) {
            decoded += try codec.append(stream.subdata(in: index..<min(index + 7, stream.count)))
        }
        try require(codec.isUpgraded, "The 101 response upgrades the connection")
        try require(decoded == [.text(first), .ping(Data([1])), .text(large)], "Masked, chunked and 64-bit frames decode")

        var fragmented = CodexRuntimeWebSocketCodec()
        let start = Data([0x01, 0x02]) + Data("ab".utf8), end = Data([0x80, 0x02]) + Data("cd".utf8)
        let parts = try fragmented.append(response + start + end + Data([0x88, 0x00]))
        try require(parts == [.text(Data("abcd".utf8)), .close], "Fragments join into one message, then close")

        let masked = CodexRuntimeWebSocketCodec.encode(opcode: 0x1, payload: Data("hi".utf8), mask: [1, 2, 3, 4])
        try require(Array(masked.prefix(6)) == [0x81, 0x82, 1, 2, 3, 4] && masked.count == 8, "Client frames are masked")

        var huge = CodexRuntimeWebSocketCodec()
        do {
            _ = try huge.append(response + Data([0x81, 0x7F, 0x80, 0, 0, 0, 0, 0, 0, 1, 0x61]))
            try require(false, "A 64-bit length with its high bit set is refused")
        } catch let error as CodexRuntimeWebSocketCodec.CodecError {
            try require(error == .oversized, "The negative length is oversized")
        }
        var control = CodexRuntimeWebSocketCodec()
        let pongs = Data((0..<50_000).flatMap { _ in [UInt8(0x8A), 0x00] })
        let afterPongs = try control.append(response + pongs + Data([0x81, 0x01, 0x61]))
        try require(afterPongs == [.text(Data("a".utf8))], "Many control frames decode without recursion")

        var rejected = CodexRuntimeWebSocketCodec()
        do {
            _ = try rejected.append(Data("HTTP/1.1 403 Forbidden\r\n\r\n".utf8))
            try require(false, "A refused upgrade throws")
        } catch let error as CodexRuntimeWebSocketCodec.CodecError {
            try require(error == .handshakeRejected("HTTP/1.1 403 Forbidden"), "The refusal keeps its status line")
        }
    }

    static func simpleTurn() async throws {
        var mapper = CodexRuntimeMapper()
        let events = try await replay("turn.jsonl", into: &mapper)
        let turn = "01a223b7-aca0-70d2-a4ca-be324a0a6909"
        try require(events.first == .turnStarted(id: turn), "A turn starts explicitly")
        try require(events.contains(.userMessage(id: "01a223b7-b620-7611-9ecf-e4d9519b3e20",
                                                 text: "Run the shell command `pwd`, then reply with the single word ok.")), "The prompt is echoed")
        let tools = events.compactMap { if case .tool(let tool) = $0 { tool } else { nil } }
        try require(tools.first?.state == .running && tools.last?.state == .completed && Set(tools.map(\.id)).count == 1,
                    "The command keeps one id from running to completed")
        try require(tools.last?.summary == "pwd" && tools.last?.output == "/tmp/heka-fixture\n" && tools.last?.name == "exec_command",
                    "The command shows without its shell wrapper and keeps its output")
        try require(events.contains(.assistantText(id: "msg_07ca8914577bd9bc016b0b311788bc87d2b60447f447c047e9", text: "ok")), "The reply streams")
        try require(events.last == .turnEnded(id: turn, outcome: .completed, error: nil), "The turn ends completed")
        try require(mapper.turnID == nil && mapper.hasHistory && mapper.unavailableModel == nil, "Nothing runs once the turn ended")
    }

    static func failedModelTurn() async throws {
        var mapper = CodexRuntimeMapper()
        let events = try await replay("turn-failed-model.jsonl", into: &mapper)
        let message = "The 'gpt-6.2-sol' model is not supported when using Codex with a ChatGPT account."
        let turn = "01a223b7-576d-7553-a01e-22ada92438bc"
        try require(!events.contains { if case .turnEnded = $0 { true } else { false } }, "A rejected model keeps the turn open for the retry")
        try require(!events.contains { if case .notice = $0 { true } else { false } }, "A final error is not repeated as a notice")
        try require(mapper.takeUnavailableModel() == .init(turnID: turn, error: message), "The mapper hands over the failed turn and its message")
        try require(mapper.unavailableModel == nil, "The failure is handed over once")

        let prompt = "Run the shell command `pwd`, then reply with the single word ok."
        mapper.hideEcho(of: prompt)
        let echo: RuntimeJSON = ["item": ["type": "userMessage", "id": "retry", "content": [["type": "text", "text": .string(prompt)]]]]
        try require(mapper.map(.notification(method: "item/started", params: echo)).isEmpty
                    && mapper.map(.notification(method: "item/completed", params: echo)).isEmpty, "The resent prompt is not shown twice")
        let next: RuntimeJSON = ["item": ["type": "userMessage", "id": "next", "content": [["type": "text", "text": .string(prompt)]]]]
        try require(mapper.map(.notification(method: "item/started", params: next)) == [.userMessage(id: "next", text: prompt)], "Only one echo is hidden")

        var history = CodexRuntimeMapper()
        let failed: RuntimeJSON = ["id": "f", "status": "failed", "error": ["message": "no", "codexErrorInfo": "modelNotFound"],
                                   "items": [["type": "userMessage", "id": "u0", "content": [["type": "text", "text": .string(prompt)]]]]]
        let retried: RuntimeJSON = ["id": "r", "status": "completed", "items": [["type": "userMessage", "id": "u1", "content": [["type": "text", "text": .string(prompt)]]]]]
        try require(history.history([failed, retried]) == [.userMessage(id: "u1", text: prompt)], "History skips the turn the model rejected")
    }

    static func approvalAndInterrupt() async throws {
        var mapper = CodexRuntimeMapper()
        let events = try await replay("approval-interrupt.jsonl", into: &mapper)
        guard let approval = events.lazy.compactMap({ if case .approvalRequested(let approval) = $0 { approval } else { nil } }).first else {
            throw NSError(domain: "The command asks for approval", code: 1)
        }
        try require(approval.id == "0" && approval.kind == .command && approval.command == "touch x" && approval.paths == ["/tmp/heka-fixture"],
                    "The approval carries the command and its directory")
        try require(approval.toolCallID == "exec-373e4329-72f2-4ebe-878c-4a0afc80312d" && approval.decisions == [.allowOnce, .allowForSession, .deny, .cancel],
                    "The approval links its tool and offers every decision")
        let requested = events.firstIndex(of: .approvalRequested(approval)) ?? 0
        try require(events.firstIndex(of: .approvalResolved(id: "0")).map { $0 > requested } == true, "serverRequest/resolved withdraws the approval")
        let ends = events.compactMap { if case .turnEnded(_, let outcome, _) = $0 { outcome } else { nil } }
        try require(ends == [.completed, .interrupted], "The second turn ends interrupted")
        let sleep = events.compactMap { if case .tool(let tool) = $0, tool.summary == "sleep 30" { tool } else { nil } }
        try require(sleep.first?.state == .running && sleep.last?.state == .failed, "An interrupted command no longer shows as running")
        try require(mapper.pendingApprovals.isEmpty, "No approval is left pending")
    }

    static func resumedHistory() throws {
        let page = try RuntimeJSON(data: Data(contentsOf: URL(fileURLWithPath: "\(fixtures)/resume-turns.json")))
        var mapper = CodexRuntimeMapper()
        let events = mapper.history(page["data"]?.array ?? [])
        try require(events.count == 3, "History replays the prompt, the command and the reply")
        if case .userMessage(_, let text) = events[0] { try require(text.hasPrefix("Run the shell command"), "History starts with the prompt") }
        if case .tool(let tool) = events[1] { try require(tool.state == .completed && tool.summary == "pwd", "History tools are final") }
        try require(events[2] == .assistantText(id: "msg_07ca8914577bd9bc016b0b311788bc87d2b60447f447c047e9", text: "ok"), "History ends with the reply")
        try require(mapper.hasHistory && mapper.turnID == nil, "A resumed thread can be attached")

        var interrupted = CodexRuntimeMapper()
        let turn: RuntimeJSON = ["id": "t", "status": "interrupted", "items": [
            ["type": "commandExecution", "id": "a", "command": "touch x", "status": "completed", "exitCode": 0],
            ["type": "commandExecution", "id": "b", "command": "sleep 30", "status": "completed", "exitCode": nil],
            ["type": "commandExecution", "id": "c", "command": "sleep 31", "status": "inProgress"],
        ]]
        let states = interrupted.history([turn]).compactMap { if case .tool(let tool) = $0 { tool.state } else { nil } }
        try require(states == [.completed, .failed, .failed], "Commands cut by an interrupt show as failed after a resume: \(states)")
    }

    static func approvalRoundTrip() async throws {
        let sent = OSAllocatedUnfairLock<[Data]>(initialState: [])
        let rpc = RuntimeRPC(framing: .lines, versionField: false) { data in sent.withLock { $0.append(data) } }
        await rpc.receive(Data(#"{"id":7,"method":"item/commandExecution/requestApproval","params":{"threadId":"t","turnId":"u","itemId":"exec-1","command":"/bin/zsh -lc 'rm -rf build'","cwd":"/w","reason":"Clean up?","startedAtMs":0,"environmentId":null,"kind":"command"}}"#.utf8))
        await rpc.close(AgentRuntimeError.exited(nil))
        var mapper = CodexRuntimeMapper()
        mapper.expectTurn("u")
        var events: [AgentRuntimeEvent] = []
        for await message in rpc.incoming { events += mapper.map(message) }
        guard case .approvalRequested(let approval) = events.first else { throw NSError(domain: "A request becomes an approval", code: 1) }
        try require(approval.command == "rm -rf build" && approval.detail == "Clean up?", "The approval shows the command and the reason")

        let reply = try mapper.reply(to: approval.id, with: .decision(.allowForSession))
        try require(reply.events == [.approvalResolved(id: "7")] && reply.requestID == 7, "Answering resolves the approval")
        let live = RuntimeRPC(framing: .lines, versionField: false) { data in sent.withLock { $0.append(data) } }
        try await live.respond(to: reply.requestID, result: reply.result ?? .null)
        let written = try RuntimeJSON(data: sent.withLock { $0.last } ?? Data())
        try require(written == ["id": 7, "result": ["decision": "acceptForSession"]], "The response carries the Codex decision without a jsonrpc field")
        do {
            _ = try mapper.reply(to: approval.id, with: .decision(.deny))
            try require(false, "A decision resolves once")
        } catch let error as AgentRuntimeError {
            try require(error == .unknownApproval, "A second answer is refused")
        }
    }

    static func request(_ id: Int, _ method: String, _ params: RuntimeJSON) -> RuntimeRPCMessage {
        .request(id: .number(Double(id)), method: method, params: params)
    }

    static func otherApprovals() throws {
        var mapper = CodexRuntimeMapper()
        _ = mapper.map(.notification(method: "turn/started", params: ["threadId": "t", "turn": ["id": "u"]]))
        _ = mapper.map(.notification(method: "item/started", params: ["item": ["type": "fileChange", "id": "patch-1", "status": "inProgress",
                                                                            "changes": [["path": "/w/a.swift", "kind": ["type": "add"], "diff": "+x"]]]]))
        let file = mapper.map(request(1, "item/fileChange/requestApproval", ["threadId": "t", "turnId": "u", "itemId": "patch-1", "startedAtMs": 0]))
        guard case .approvalRequested(let change) = file.first else { throw NSError(domain: "File changes ask for approval", code: 1) }
        try require(change.kind == .fileChange && change.paths == ["/w/a.swift"] && change.diff == "/w/a.swift\n+x", "The change shows its paths and diff")
        let declined = try mapper.reply(to: "1", with: .decision(.deny))
        try require(declined.result == ["decision": "decline"], "Deny declines the change")

        _ = mapper.map(request(2, "item/permissions/requestApproval", ["threadId": "t", "turnId": "u", "itemId": "i", "cwd": "/w", "reason": "Network",
                                                                        "startedAtMs": 0, "environmentId": nil,
                                                                        "permissions": ["network": ["enabled": true], "fileSystem": nil]]))
        let granted = try mapper.reply(to: "2", with: .decision(.allowForSession))
        try require(granted.result == ["permissions": ["network": ["enabled": true]], "scope": "session"], "Granted permissions echo the request for the session")

        let questions = mapper.map(request(3, "item/tool/requestUserInput", ["threadId": "t", "turnId": "u", "itemId": "q", "isBlocking": true, "questions": [
            ["id": "color", "header": "Color", "question": "Which color?", "isOther": false, "isSecret": false, "options": [["label": "Red", "description": ""]]],
            ["id": "name", "header": "Name", "question": "Which name?", "isOther": true, "isSecret": false, "options": nil],
        ]]))
        let asked = questions.compactMap { if case .approvalRequested(let approval) = $0 { approval } else { nil } }
        try require(asked.map(\.id) == ["3#color", "3#name"] && asked[0].choices == ["Red"] && !asked[0].allowsFreeform && asked[1].allowsFreeform,
                    "Each question becomes its own prompt")
        let partial = try mapper.reply(to: "3#color", with: .answer("Red"))
        try require(partial.result == nil && partial.events == [.approvalResolved(id: "3#color")], "The request waits for every answer")
        let complete = try mapper.reply(to: "3#name", with: .answer("Heka"))
        try require(complete.result == ["answers": ["color": ["answers": ["Red"]], "name": ["answers": ["Heka"]]]], "All answers are sent together")

        _ = mapper.map(request(4, "mcpServer/elicitation/request", ["threadId": "t", "turnId": "u", "serverName": "docs", "mode": "url",
                                                                     "message": "Sign in", "url": "https://example.com", "elicitationId": "e", "_meta": nil]))
        let cancelled = try mapper.reply(to: "4", with: .decision(.cancel))
        try require(cancelled.result == ["action": "cancel", "content": nil, "_meta": nil], "Elicitations can be cancelled")

        _ = mapper.map(request(5, "item/commandExecution/requestApproval", ["threadId": "t", "turnId": "u", "itemId": "x", "command": "ls"]))
        do {
            _ = try mapper.reply(to: "5", with: .answer("yes"))
            try require(false, "A command approval needs a decision")
        } catch AgentRuntimeError.protocolError {}
        let ended = mapper.map(.notification(method: "turn/completed", params: ["threadId": "t", "turn": ["id": "u", "status": "completed", "error": nil]]))
        try require(ended.first == .approvalResolved(id: "5") && mapper.pendingApprovals.isEmpty, "A finished turn withdraws its approvals")

        mapper.expectTurn("v")
        _ = mapper.map(request(7, "item/commandExecution/requestApproval", ["threadId": "t", "turnId": "v", "itemId": "y", "command": "ls"]))
        let closed = mapper.map(.notification(method: "thread/closed", params: ["threadId": "t"]))
        try require(closed == [.approvalResolved(id: "7"), .idle] && mapper.turnID == nil, "A closed thread reports that no turn runs")
        try require(mapper.map(.notification(method: "thread/closed", params: ["threadId": "t"])).isEmpty, "An idle thread closes quietly")
        try require(mapper.map(request(6, "account/chatgptAuthTokens/refresh", [:])).isEmpty, "Unknown requests are left to the server actor")
    }

    static func deltasAndHelpers() throws {
        var mapper = CodexRuntimeMapper()
        _ = mapper.map(.notification(method: "item/agentMessage/delta", params: ["itemId": "m", "delta": "Hel"]))
        let text = mapper.map(.notification(method: "item/agentMessage/delta", params: ["itemId": "m", "delta": "lo"]))
        try require(text == [.assistantText(id: "m", text: "Hello")], "Deltas accumulate into the full text")
        _ = mapper.map(.notification(method: "item/reasoning/summaryTextDelta", params: ["itemId": "r", "delta": "One", "summaryIndex": 0]))
        let reasoning = mapper.map(.notification(method: "item/reasoning/summaryTextDelta", params: ["itemId": "r", "delta": "Two", "summaryIndex": 1]))
        try require(reasoning == [.reasoning(id: "r", text: "One\n\nTwo")], "Reasoning summaries join their parts")
        try require(mapper.map(.notification(method: "item/started", params: ["item": ["type": "agentMessage", "id": "n", "text": ""]])).isEmpty,
                    "An empty message is not shown before it streams")
        let retry = mapper.map(.notification(method: "error", params: ["willRetry": true, "error": ["message": "Reconnecting"]]))
        try require(retry == [.notice("Reconnecting")], "A retried error becomes a notice")
        try require(mapper.map(.notification(method: "error", params: ["willRetry": false, "error": ["message": "x"]])).isEmpty,
                    "A final error waits for turn/completed")

        try require(CodexRuntimeMapper.displayCommand("/bin/zsh -lc 'touch x'") == "touch x", "Quoted shell wrappers are removed")
        try require(CodexRuntimeMapper.displayCommand("/bin/zsh -lc pwd") == "pwd" && CodexRuntimeMapper.displayCommand("git status") == "git status",
                    "Other commands are kept")
        try require(CodexRuntimeServer.threadID(of: .notification(method: "thread/started", params: ["thread": ["id": "a"]])) == "a"
                    && CodexRuntimeServer.threadID(of: .request(id: 1, method: "x", params: ["threadId": "b"])) == "b"
                    && CodexRuntimeServer.threadID(of: .notification(method: "account/updated", params: [:])) == nil, "Messages route by thread")
        try require(CodexRuntimeServer.agentVersion("heka/0.165.0 (Mac OS 27.2.1; arm64) Heka (heka; 0)") == "0.165.0", "The Codex version is read from the user agent")
        let socket = CodexRuntimeServer.defaultSocketPath()
        let folder = (socket as NSString).deletingLastPathComponent
        defer { try? FileManager.default.removeItem(atPath: folder) }
        try require(socket.utf8.count <= 103, "The socket path fits in sockaddr_un")
        let permissions = (try? FileManager.default.attributesOfItem(atPath: folder)[.posixPermissions] as? Int) ?? 0
        try require(permissions == 0o700 && socket != CodexRuntimeServer.defaultSocketPath(), "The socket lives in a private, unpredictable folder")
        try require(CodexRuntime.isUnloaded(RuntimeRPCError(code: -32600, message: "thread not loaded: abc"))
                    && CodexRuntime.isUnloaded(RuntimeRPCError(code: -32600, message: "thread not found: abc"))
                    && !CodexRuntime.isUnloaded(RuntimeRPCError(code: -32600, message: "turn already running")), "Only a missing thread is reloaded")
    }
}

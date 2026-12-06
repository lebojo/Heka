import Foundation

enum OpenCodeRuntimePanelTests {
    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message: message) }
    }

    static func load(_ name: String, in fixtures: URL) throws -> RuntimeJSON {
        try RuntimeJSON(data: Data(contentsOf: fixtures.appendingPathComponent(name + ".json")))
    }

    static func run(fixtures: URL) throws {
        try resolvesCommands()
        try mapsAgents(try load("agents", in: fixtures))
        try mapsServers(try load("mcp", in: fixtures))
        try mapsModels()
        try mapsSkills()
        try mapsPlugins()
        let session = try load("session", in: fixtures)
        try mapsPermissions(session)
        try mapsTimeline(try load("messages", in: fixtures)["data"]?.array ?? [], session: session)
        try mapsUsage(session)
        try mapsStats(try load("stats", in: fixtures))
        try mapsDiff()
        print("PASS OpenCode runtime panels")
    }

    static func resolvesCommands() throws {
        try require(OpenCodeRuntimePanel(command: "mcp") == .mcps && OpenCodeRuntimePanel(command: "effort") == .variants
                    && OpenCodeRuntimePanel(command: "init") == nil, "Aliases resolve to their panel")
        try require(OpenCodeRuntimeCatalog(commands: ["init"], skills: ["deploy": "s"]).claims("deploy"), "A skill claims its name")
    }

    static func mapsAgents(_ list: RuntimeJSON) throws {
        let panel = OpenCodeRuntimePanels.agents(list, current: "plan")
        let primary = panel.sections.first?.items ?? []
        try require(primary.map(\.id) == ["build", "plan"], "Only visible primary agents can be selected: \(primary.map(\.id))")
        try require(primary.map(\.state) == [.unselected, .selected] && primary.allSatisfy { $0.primaryAction == "select" },
                    "The session's agent is selected")
        try require(panel.sections.last?.items.map(\.id) == ["general", "explore"] && panel.sections.last?.items.first?.state == nil,
                    "Subagents are listed without a choice")
        try require(OpenCodeRuntimePanels.agents(list, current: nil).sections.first?.items.first?.state == .selected,
                    "Without an agent the first primary one is current")
        let modes = OpenCodeRuntimeOptions.modes(in: list)
        try require(modes.map(\.id) == ["build", "plan"], "The picker offers the visible primary agents: \(modes.map(\.id))")
        try require(modes.map(\.systemImage) == ["hammer", "list.bullet.clipboard"] && modes.first?.name == "Build"
                    && modes.first?.summary == "The default agent. Executes tools based on configured permissions.", "Each mode has an icon, a name and a summary")
        let custom: RuntimeJSON = ["data": [["id": "docs", "name": "Docs", "description": "Writes docs\nSecond line", "mode": "all", "hidden": false],
                                            ["id": "docs", "name": "Again", "mode": "primary"], ["id": "secret", "name": "Secret", "mode": "primary", "hidden": true]]]
        try require(OpenCodeRuntimeOptions.modes(in: custom) == [NativeAgentMode(id: "docs", name: "Docs", summary: "Writes docs", systemImage: "person.crop.circle")],
                    "A user agent is a mode once, with the first line of its description, and hidden agents are left out")
        try require(OpenCodeRuntimeOptions.modes(in: nil).isEmpty, "No agent list means no modes")
        let start = AgentRuntimeStart(directory: "/tmp/project", model: "opencode/free", mode: "plan")
        let body = OpenCodeRuntime.sessionBody(for: start, in: "/tmp/project", policy: .openCodeDefaults)
        try require(body["agent"] == "plan" && body["location"] == ["directory": "/tmp/project"] && body["model"] != nil, "A new session starts with the chosen agent")
        try require(OpenCodeRuntime.sessionBody(for: AgentRuntimeStart(directory: "/tmp/project"), in: "/tmp/project", policy: .openCodeDefaults)["agent"] == nil,
                    "A session without a mode leaves the agent to OpenCode")
    }

    static func mapsServers(_ list: RuntimeJSON) throws {
        let items = OpenCodeRuntimePanels.mcps(list).sections.first?.items ?? []
        try require(items.map(\.id) == ["broken", "claude"], "Servers keep their names as ids")
        try require(items[0].state == .failed && items[0].detail?.contains("NotFound") == true && items[0].actions.map(\.id) == ["connect"],
                    "A failed server shows its error and can be retried")
        try require(items[1].state == .on && items[1].primaryAction == "disconnect" && items[1].actions.map(\.id) == ["reconnect"],
                    "A connected server toggles off")
        let off: RuntimeJSON = ["data": [["name": "a", "status": ["status": "disabled"]], ["name": "b", "status": ["status": "needs_auth", "error": "x"]]]]
        let offItems = OpenCodeRuntimePanels.mcps(off).sections.first?.items ?? []
        try require(offItems.first?.state == .off && offItems.first?.primaryAction == "connect", "A disconnected server toggles on")
        try require(offItems.last?.primaryAction == nil && offItems.last?.state == .failed, "A server waiting for sign-in can't be toggled")
        try require(OpenCodeRuntimePanels.mcps(["data": []]).message != nil, "An empty list explains where servers come from")
        let connect = OpenCodeRuntimePanelCall.mcp("connect", server: "my server", directory: "/tmp/p")
        try require(connect == [OpenCodeRuntimePanelCall(method: "POST", path: "/api/experimental/mcp/my%20server/connect",
                                                         query: [URLQueryItem(name: "location[directory]", value: "/tmp/p")])],
                    "Connecting posts to the server's connect route in the session folder")
        try require(OpenCodeRuntimePanelCall.mcp("reconnect", server: "a", directory: nil)?.map(\.path)
                    == ["/api/experimental/mcp/a/disconnect", "/api/experimental/mcp/a/connect"], "Reconnecting disconnects first")
        try require(OpenCodeRuntimePanelCall.mcp("remove", server: "a", directory: nil) == nil, "Unknown actions are refused")
    }

    static func mapsModels() throws {
        var options = NativeAgentOptions()
        options.models = [NativeAgentModel(id: "opencode/free", name: "Free", efforts: ["low", "high"], isDefault: true),
                          NativeAgentModel(id: "ollama/qwen", name: "Qwen")]
        options.model = "ollama/qwen"
        let models = OpenCodeRuntimePanels.models(options)
        try require(models.sections.map(\.id) == ["opencode", "ollama"] && models.isSearchable, "Models are grouped by provider")
        try require(models.sections.last?.items.first?.state == .selected && models.sections.first?.items.first?.state == .unselected,
                    "The current model is selected")
        try require(OpenCodeRuntimePanels.variants(options).sections.isEmpty, "A model without variants has none to pick")
        options.model = "opencode/free"
        options.effort = "high"
        let variants = OpenCodeRuntimePanels.variants(options).sections.first?.items ?? []
        try require(variants.map(\.id) == ["default", "low", "high"] && variants.map(\.state) == [.unselected, .unselected, .selected],
                    "Variants start with the default one")
    }

    static func mapsSkills() throws {
        let list: RuntimeJSON = ["data": [
            ["id": "opencode", "name": "OpenCode", "description": "About OpenCode", "path": "skill://opencode/SKILL.md", "content": "# OpenCode"],
            ["id": "skill_2", "name": "with space", "path": "/tmp/p/.opencode/skills/x/SKILL.md", "content": "", "autoinvoke": false]]]
        let items = OpenCodeRuntimePanels.skills(list, usable: ["OpenCode"]).sections.first?.items ?? []
        try require(items.first?.primaryAction == "use" && items.first?.actions.first?.input?.isMultiline == true
                    && items.first?.badges == ["builtin"] && items.first?.detail?.contains("# OpenCode") == true,
                    "A skill can be used with a request and shows its content")
        try require(items.last?.primaryAction == nil && items.last?.badges == ["project", "manual"], "A skill without a command name can't be used")
    }

    static func mapsPlugins() throws {
        let list: RuntimeJSON = ["data": [
            ["id": "pkg", "source": ["type": "package", "target": "opencode-x", "version": "1.0.0", "outdated": true],
             "features": ["server": true], "state": ["status": "active"]],
            ["source": ["type": "local", "path": "/tmp/p/plugin.ts"], "features": ["tui": true],
             "state": ["status": "failed", "error": "Boom"]]]]
        let panel = OpenCodeRuntimePanels.plugins(list)
        let items = panel.sections.first?.items ?? []
        try require(items.first?.actions.map(\.id) == ["update"] && items.first?.badges.contains("server") == true && panel.actions.map(\.id) == ["check"],
                    "An outdated package can be updated")
        try require(items.last?.id == "/tmp/p/plugin.ts" && items.last?.state == .failed && items.last?.detail == "Boom",
                    "A failed local plugin shows its error")
        let builtin: RuntimeJSON = ["data": [["id": "opencode.agent", "source": ["type": "builtin"], "features": ["server": true], "state": ["status": "active"]]]]
        try require(OpenCodeRuntimePanels.plugins(builtin).sections.map(\.id) == ["builtin"] && OpenCodeRuntimePanels.plugins(builtin).actions.isEmpty,
                    "Built-in plugins are listed apart")
    }

    static func mapsPermissions(_ session: RuntimeJSON) throws {
        let saved: RuntimeJSON = ["data": [["id": "per_1", "projectID": "p", "action": "shell", "resource": "npm test", "time": ["created": 1]]]]
        let panel = OpenCodeRuntimePanels.permissions(session: session, saved: saved)
        let rules = panel.sections.first?.items ?? []
        try require(rules.count == 4 && rules.map { !$0.actions.isEmpty } == [false, false, true, false],
                    "Only granted rules can be revoked; asking rules and skipped permissions stay")
        try require(panel.sections.last?.items.first?.id == "saved:per_1", "Saved permissions are listed")
        let revoke = OpenCodeRuntimePanelCall.revoke(rules[2].id, session: session, sessionID: "ses_1")
        try require(revoke?.method == "PATCH" && revoke?.body?["permissions"]?.array?.count == 3
                    && revoke?.body?["permissions"]?.array?.contains(["action": "shell", "resource": "git status*", "effect": "allow"]) == false,
                    "Revoking a session rule removes only that rule")
        try require(OpenCodeRuntimePanelCall.revoke(rules[0].id, session: session, sessionID: "ses_1") == nil, "Asking rules can't be removed")
        try require(OpenCodeRuntimePanelCall.revoke(rules[3].id, session: session, sessionID: "ses_1") == nil, "Skipped permissions can't be removed")
        try require(OpenCodeRuntimePanelCall.revoke("saved:per_1", session: session, sessionID: "ses_1")
                    == OpenCodeRuntimePanelCall(method: "DELETE", path: "/api/permission/saved/per_1"), "Saved permissions are deleted")
    }

    static func mapsTimeline(_ messages: [RuntimeJSON], session: RuntimeJSON) throws {
        let panel = OpenCodeRuntimePanels.timeline(messages, session: session)
        let items = panel.sections.first?.items ?? []
        try require(items.map(\.title) == ["reply ok", "reply ok again"], "The timeline lists user messages: \(items.map(\.title))")
        try require(items.map(\.badges) == [[], ["undone"]] && items.map { $0.actions.map(\.id) } == [["revert"], []],
                    "Messages after the revert boundary read as undone")
        try require(panel.actions.map(\.id) == ["undo", "redo"] && panel.message != nil, "A staged revert offers redo")
        try require(OpenCodeRuntimePanels.undoTarget(messages, boundary: OpenCodeRuntimePanels.revertBoundary(session)) == items.first?.id,
                    "Undo moves before the last visible user message")
        try require(OpenCodeRuntimePanels.undoTarget(messages, boundary: nil) == items.last?.id, "Without a revert undo takes the last message")
        let fresh = OpenCodeRuntimePanels.timeline([], session: ["data": [:]], id: "undo")
        try require(fresh.actions.isEmpty && fresh.title == "Undo" && fresh.sections.isEmpty, "An empty session has nothing to undo")
    }

    static func mapsUsage(_ session: RuntimeJSON) throws {
        let model: RuntimeJSON = ["name": "Free", "limit": ["context": 1_048_576]]
        let limits: RuntimeJSON = ["data": ["workspace": ["id": "wrk_1", "usageURL": "https://example.com/usage"],
                                            "go": ["rolling": ["percent": .number(12.4), "limited": false, "resetsAt": 1_796_073_298_156],
                                                   "weekly": ["percent": 100, "limited": true, "resetsAt": 1_796_073_298_156],
                                                   "monthly": ["percent": 3, "limited": false, "resetsAt": 1_796_073_298_156]],
                                            "budgets": [["id": "b1", "limit": 20, "spent": 5, "scope": "each", "per": "set", "coverage": "all",
                                                         "models": [], "vendors": [], "picked": true, "shared": false, "resetsAt": 1]]]]
        let panel = OpenCodeRuntimePanels.usage(session: session, model: model, limits: limits)
        try require(panel.sections.map(\.id) == ["session", "go", "budgets"], "Usage lists the session, Go and budgets")
        try require(panel.sections[0].items.first?.subtitle == 13161.formatted() && panel.sections[0].items.last?.id == "context",
                    "Session tokens come from the session")
        try require(panel.sections[1].items.map(\.state) == [nil, .failed, nil], "A reached limit is flagged")
        let signedOut = OpenCodeRuntimePanels.usage(session: session, model: nil, limits: ["data": nil])
        try require(signedOut.sections.count == 1 && signedOut.sections[0].footer != nil, "Signed out usage explains how to see limits")
    }

    static func mapsStats(_ stats: RuntimeJSON) throws {
        let panel = OpenCodeRuntimePanels.stats(stats)
        try require(panel.sections.first?.items.first?.subtitle == 13.formatted() && panel.sections.first?.footer != nil,
                    "Statistics show the session count and range")
        try require(panel.sections.last?.items.first?.title == "ollama/gpt-oss:20b", "Statistics list models")
    }

    static func mapsDiff() throws {
        let files: RuntimeJSON = ["data": [["file": "x", "patch": "@@ -0,0 +1 @@\n+hello", "additions": 1, "deletions": 0, "status": "added"]]]
        let item = OpenCodeRuntimePanels.diff(files).sections.first?.items.first
        try require(item?.id == "x" && item?.subtitle == "+1 −0" && item?.badges == ["added"] && item?.detail?.contains("+hello") == true,
                    "A changed file shows its patch")
        try require(OpenCodeRuntimePanels.diff(["data": []]).message != nil, "No change is said")
    }
}

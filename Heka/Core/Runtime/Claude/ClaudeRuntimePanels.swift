import Foundation

enum ClaudeRuntimePanels {
    typealias Item = AgentPanel.Item
    typealias Action = AgentPanel.Action
    typealias ID = ClaudeRuntimePanelAction.ID

    static func mcp(_ response: RuntimeJSON?) -> AgentPanel {
        let servers = response?["mcpServers"]?.array ?? []
        let groups = Dictionary(grouping: servers, by: serverGroup)
        let sections = ["project", "local", "user", "plugin", "claudeai", "other"].compactMap { group -> AgentPanel.Section? in
            guard let members = groups[group], !members.isEmpty else { return nil }
            return AgentPanel.Section(id: group, title: groupTitle(group), items: members.compactMap(server))
        }
        return AgentPanel(id: ClaudeRuntimePanelKind.mcp.rawValue, title: String(localized: "MCP Servers"),
                          message: sections.isEmpty ? String(localized: "No MCP servers are configured.") : nil,
                          isSearchable: servers.count > 8, sections: sections)
    }

    static func skills(context: RuntimeJSON?, settings: RuntimeJSON?, overrides: [String: String],
                       summaries: [String: String], remembered: [String: Item]) -> AgentPanel {
        let persisted = settings?["effective"]?["skillOverrides"]?.object?.compactMapValues(\.string) ?? [:]
        let effective = persisted.merging(overrides) { $1 }
        var items: [String: (group: String, item: Item)] = [:]
        for skill in context?["skills"]?["skillFrontmatter"]?.array ?? [] {
            guard let name = skill["name"]?.string, !name.isEmpty else { continue }
            let source = skill["source"]?.string ?? ""
            var badges = [sourceLabel(source, plugin: skill["pluginName"]?.string)]
            if let tokens = skill["tokens"]?.int { badges.append(tokenCount(tokens)) }
            if let mode = effective[name], mode != "on", mode != "off" { badges.append(mode) }
            let isOff = effective[name] == "off"
            let item = Item(id: name, title: name, subtitle: summaries[name], detail: skill["path"]?.string.map(abbreviated),
                            badges: badges, state: isOff ? .off : .on, primaryAction: isOff ? ID.enable : ID.disable,
                            actions: isOff ? [] : [Action(id: ID.use, title: String(localized: "Use Skill"), symbol: "play")])
            items[name] = (skillGroup(source), item)
        }
        for (name, mode) in effective where mode == "off" && items[name] == nil {
            var item = remembered[name] ?? Item(id: name, title: name, subtitle: summaries[name])
            item.state = .off
            item.primaryAction = ID.enable
            item.actions = []
            items[name] = (remembered[name].map { _ in "remembered" } ?? "other", item)
        }
        let grouped = Dictionary(grouping: items.values, by: \.group)
        let sections = ["project", "user", "plugin", "claudeai", "builtin", "remembered", "other"].compactMap { group -> AgentPanel.Section? in
            guard let members = grouped[group], !members.isEmpty else { return nil }
            let title = group == "remembered" ? String(localized: "Turned Off") : groupTitle(group)
            return AgentPanel.Section(id: group, title: title, items: members.map(\.item).sorted { $0.title < $1.title })
        }
        let summary = context?["skills"].flatMap { skills -> String? in
            guard let included = skills["includedSkills"]?.int, let tokens = skills["tokens"]?.int else { return nil }
            return String(localized: "\(included) skills loaded · \(tokenCount(tokens))")
        }
        var panel = AgentPanel(id: ClaudeRuntimePanelKind.skills.rawValue, title: String(localized: "Skills"),
                               message: sections.isEmpty ? String(localized: "No skills are installed.") : summary,
                               isSearchable: items.count > 8, sections: sections,
                               actions: [Action(id: ID.reload, title: String(localized: "Reload Skills"), symbol: "arrow.clockwise")])
        if !panel.sections.isEmpty {
            panel.sections[panel.sections.count - 1].footer = String(localized: "Turning a skill off applies to this session only.")
        }
        return panel
    }

    static func agents(_ agents: [RuntimeJSON], context: RuntimeJSON?) -> AgentPanel {
        let custom = Dictionary((context?["agents"]?.array ?? []).compactMap { agent in agent["agentType"]?.string.map { ($0, agent) } }) { first, _ in first }
        let items = agents.compactMap { agent -> (custom: Bool, item: Item)? in
            guard let name = agent["name"]?.string, !name.isEmpty else { return nil }
            let details = custom[name]
            var badges = details.map { [sourceLabel($0["source"]?.string ?? "", plugin: nil)] } ?? []
            if let model = agent["model"]?.string, !model.isEmpty { badges.append(model) }
            let ask = Action(id: ID.ask, title: String(localized: "Ask This Agent…"), symbol: "paperplane",
                             input: AgentPanel.Input(title: String(localized: "What should \(name) do?"), isMultiline: true))
            return (details != nil, Item(id: name, title: name, subtitle: agent["description"]?.string,
                                         detail: details?["path"]?.string.map(abbreviated), badges: badges, actions: [ask]))
        }
        let sections = [(true, "custom", String(localized: "Custom Agents")), (false, "builtin", String(localized: "Built-in Agents"))]
            .compactMap { isCustom, id, title -> AgentPanel.Section? in
                let members = items.filter { $0.custom == isCustom }.map(\.item)
                return members.isEmpty ? nil : AgentPanel.Section(id: id, title: title, items: members)
            }
        let create = Action(id: ID.create, title: String(localized: "New Agent…"), symbol: "plus",
                            input: AgentPanel.Input(title: String(localized: "Describe the new agent"),
                                                    placeholder: String(localized: "Reviews Swift code for concurrency issues"), isMultiline: true))
        return AgentPanel(id: ClaudeRuntimePanelKind.agents.rawValue, title: String(localized: "Agents"),
                          message: sections.isEmpty ? String(localized: "No agents are available.") : nil,
                          isSearchable: items.count > 8, sections: sections, actions: [create])
    }

    static func outputStyles(_ styles: [String], current: String?) -> AgentPanel {
        let selected = current ?? "default"
        let items = styles.map { style in
            Item(id: style, title: style == "default" ? String(localized: "Default") : style,
                 state: style == selected ? .selected : .unselected, primaryAction: ID.select)
        }
        return AgentPanel(id: ClaudeRuntimePanelKind.outputStyle.rawValue, title: String(localized: "Output Style"),
                          sections: [AgentPanel.Section(id: "styles", footer: String(localized: "Saved in this project’s local settings (.claude/settings.local.json)."), items: items)])
    }

    static func tasks(_ tasks: [RuntimeJSON], outputs: [String: String]) -> AgentPanel {
        let items = tasks.compactMap { task -> Item? in
            guard let id = task["task_id"]?.string ?? task["id"]?.string else { return nil }
            let type = task["task_type"]?.string ?? task["type"]?.string ?? ""
            let kind = [type, task["subagent_type"]?.string].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
            var actions: [Action] = []
            if !type.contains("agent") { actions.append(Action(id: ID.output, title: String(localized: "Show Output"), symbol: "text.alignleft")) }
            actions.append(Action(id: ID.stop, title: String(localized: "Stop"), symbol: "stop.circle", role: .destructive,
                                  confirmation: String(localized: "Stop this task?")))
            return Item(id: id, title: task["description"]?.string ?? id, subtitle: kind.isEmpty ? nil : kind,
                        detail: outputs[id], state: .running, actions: actions)
        }
        return AgentPanel(id: ClaudeRuntimePanelKind.tasks.rawValue, title: String(localized: "Background Tasks"),
                          message: items.isEmpty ? String(localized: "No background tasks are running.") : nil,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "tasks", items: items)])
    }

    static func memory(_ context: RuntimeJSON?, contents: [String: String]) -> AgentPanel {
        let items = (context?["memoryFiles"]?.array ?? []).compactMap { file -> Item? in
            guard let path = file["path"]?.string else { return nil }
            let subtitle = [file["type"]?.string, file["tokens"]?.int.map(tokenCount)].compactMap(\.self).joined(separator: " · ")
            return Item(id: path, title: abbreviated(path), subtitle: subtitle.isEmpty ? nil : subtitle, detail: contents[path], primaryAction: ID.open,
                        actions: [Action(id: ID.open, title: String(localized: "Open"), symbol: "doc.text"),
                                  Action(id: ID.reveal, title: String(localized: "Show in Finder"), symbol: "folder")])
        }
        return AgentPanel(id: ClaudeRuntimePanelKind.memory.rawValue, title: String(localized: "Memory"),
                          message: items.isEmpty ? String(localized: "No memory files are loaded.") : nil,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "files", footer: String(localized: "Claude loads these files at the start of every session."), items: items)],
                          actions: [Action(id: ID.userMemory, title: String(localized: "Edit User Memory"), symbol: "person"),
                                    Action(id: ID.projectMemory, title: String(localized: "Edit Project Memory"), symbol: "folder")])
    }

    static func server(_ server: RuntimeJSON) -> Item? {
        guard let name = server["name"]?.string, !name.isEmpty else { return nil }
        let status = server["status"]?.string ?? ""
        let tools = (server["tools"]?.array ?? []).compactMap { $0["name"]?.string }
        let isDisabled = status == "disabled"
        var actions: [Action] = []
        if status == "needs-auth" { actions.append(Action(id: ID.authenticate, title: String(localized: "Authenticate"), symbol: "person.badge.key")) }
        if !isDisabled { actions.append(Action(id: ID.reconnect, title: String(localized: "Reconnect"), symbol: "arrow.clockwise")) }
        let info = server["serverInfo"].flatMap { info in info["name"]?.string.map { [$0, info["version"]?.string ?? ""].joined(separator: " ").trimmingCharacters(in: .whitespaces) } }
        let detail = [server["error"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), info,
                      tools.isEmpty ? nil : tools.joined(separator: "\n")].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "\n\n")
        return Item(id: name, title: name, subtitle: statusText(status, tools: tools.count), detail: detail.isEmpty ? nil : detail,
                    badges: server["config"]?["type"]?.string.flatMap { $0.hasPrefix("claudeai") ? nil : [$0] } ?? [],
                    state: isDisabled ? .off : .on, primaryAction: isDisabled ? ID.enable : ID.disable, actions: actions)
    }

    static func statusText(_ status: String, tools: Int) -> String {
        switch status {
        case "connected": tools > 0 ? String(localized: "Connected · \(tools) tools") : String(localized: "Connected")
        case "failed": String(localized: "Failed to connect")
        case "needs-auth": String(localized: "Needs authentication")
        case "pending": String(localized: "Connecting…")
        case "disabled": String(localized: "Disabled")
        default: status
        }
    }

    static func sourceLabel(_ source: String, plugin: String?) -> String {
        switch source {
        case "userSettings", "user": String(localized: "User")
        case "projectSettings", "project": String(localized: "Project")
        case "localSettings", "local": String(localized: "Local")
        case "policySettings", "managed": String(localized: "Managed")
        case "flagSettings", "cliArg": String(localized: "Launch flag")
        case "plugin": plugin ?? String(localized: "Plugin")
        case "bundled", "builtin", "built-in": String(localized: "Built-in")
        case "syncedSkills": String(localized: "claude.ai")
        case "session": String(localized: "This session")
        case "command": String(localized: "Command")
        default: source
        }
    }

    static func tokenCount(_ tokens: Int) -> String {
        String(localized: "\(tokens.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))) tokens")
    }

    static func abbreviated(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private static func serverGroup(_ server: RuntimeJSON) -> String {
        if server["source"]?.string == "plugin" || server["name"]?.string?.hasPrefix("plugin:") == true { return "plugin" }
        let scope = server["scope"]?.string ?? ""
        return ["project", "local", "user", "claudeai"].contains(scope) ? scope : "other"
    }

    private static func skillGroup(_ source: String) -> String {
        switch source {
        case "projectSettings": "project"
        case "userSettings": "user"
        case "plugin": "plugin"
        case "bundled", "builtin", "built-in": "builtin"
        case "syncedSkills": "claudeai"
        default: "other"
        }
    }

    private static func groupTitle(_ group: String) -> String {
        switch group {
        case "project": String(localized: "Project")
        case "local": String(localized: "Local")
        case "user": String(localized: "User")
        case "plugin": String(localized: "Plugins")
        case "claudeai": String(localized: "claude.ai")
        case "builtin": String(localized: "Built-in")
        default: String(localized: "Other")
        }
    }
}

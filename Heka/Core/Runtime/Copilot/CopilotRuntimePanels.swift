import Foundation

struct CopilotRuntimePanelState: Equatable, Sendable {
    var message: String?
    var tools: [String: [RuntimeJSON]] = [:]
    var marketplace: String?
    var marketplacePlugins: [RuntimeJSON] = []
    var subcommands: RuntimeJSON?
}

enum CopilotRuntimePanels {
    static func itemID(_ prefix: String, _ name: String) -> String { "\(prefix):\(name)" }

    static func name(in itemID: String?, prefix: String) -> String? {
        guard let itemID, itemID.hasPrefix(prefix + ":") else { return nil }
        let name = String(itemID.dropFirst(prefix.count + 1))
        return name.isEmpty ? nil : name
    }

    static func skills(_ list: RuntimeJSON, state: CopilotRuntimePanelState) -> AgentPanel {
        let skills = list["skills"]?.array ?? []
        let groups: [(id: String, title: String, sources: Set<String>)] = [
            ("project", String(localized: "Project"), ["project", "inherited"]),
            ("personal", String(localized: "Personal"), ["personal-copilot", "personal-agents"]),
            ("plugin", String(localized: "Plugins"), ["plugin"]),
            ("other", String(localized: "Other"), ["custom", "sdk", "mcp"]),
            ("builtin", String(localized: "Built-in"), ["builtin"]),
        ]
        let sections = groups.compactMap { group -> AgentPanel.Section? in
            let items = skills.filter { group.sources.contains($0["source"]?.string ?? "custom") }.compactMap(skill)
            return items.isEmpty ? nil : AgentPanel.Section(id: group.id, title: group.title, items: items)
        }
        return AgentPanel(id: CopilotRuntimePanelKind.skills.rawValue, title: String(localized: "Skills"),
                          message: state.message ?? (sections.isEmpty ? String(localized: "No skills found.") : nil),
                          isSearchable: true, sections: sections,
                          actions: [addSkill, reload])
    }

    private static func skill(_ skill: RuntimeJSON) -> AgentPanel.Item? {
        guard let name = skill["name"]?.string else { return nil }
        let enabled = skill["enabled"]?.bool ?? true
        let invocable = skill["userInvocable"]?.bool ?? false
        var badges = [skill["source"]?.string].compactMap(\.self)
        if let plugin = skill["pluginName"]?.string { badges.append(plugin) }
        if invocable { badges.append("/" + (skill["commandName"]?.string ?? name)) }
        var actions: [AgentPanel.Action] = []
        if invocable && enabled { actions.append(AgentPanel.Action(id: "use", title: String(localized: "Use Skill"), symbol: "play")) }
        return AgentPanel.Item(id: itemID("skill", name), title: name, subtitle: skill["description"]?.string,
                               detail: skill["path"]?.string, badges: badges, state: enabled ? .on : .off,
                               primaryAction: enabled ? "disable" : "enable", actions: actions)
    }

    static func mcp(configured: RuntimeJSON, live: RuntimeJSON?, state: CopilotRuntimePanelState) -> AgentPanel {
        let running = Dictionary((live?["servers"]?.array ?? []).compactMap { server in server["name"]?.string.map { ($0, server) } }) { first, _ in first }
        var names = (configured["servers"]?.array ?? []).compactMap { $0["name"]?.string }
        names += running.keys.sorted().filter { !names.contains($0) }
        let configuredByName = Dictionary((configured["servers"]?.array ?? []).compactMap { server in server["name"]?.string.map { ($0, server) } }) { first, _ in first }
        let items = names.map { name in
            mcpServer(name, configured: configuredByName[name], live: running[name], tools: state.tools[name])
        }
        let sections = items.isEmpty ? [] : [AgentPanel.Section(id: "servers", items: items)]
        return AgentPanel(id: CopilotRuntimePanelKind.mcp.rawValue, title: String(localized: "MCP Servers"),
                          message: state.message ?? (items.isEmpty ? String(localized: "No MCP servers configured.") : nil),
                          isSearchable: items.count > 8, sections: sections, actions: [reload])
    }

    private static func mcpServer(_ name: String, configured: RuntimeJSON?, live: RuntimeJSON?, tools: [RuntimeJSON]?) -> AgentPanel.Item {
        let status = live?["status"]?.string ?? configured?["live"]?["status"]?.string
        let enabled = configured?["enabled"]?.bool ?? (status != "disabled")
        let source = configured?["source"]?.string ?? live?["source"]?.string
        let error = live?["error"]?.string ?? configured?["live"]?["error"]?.string
        var badges = [source].compactMap(\.self)
        if let plugin = configured?["sourcePlugin"]?.string ?? live?["sourcePlugin"]?.string { badges.append(plugin) }
        var detail = [error].compactMap(\.self)
        if let tools {
            detail.append(tools.isEmpty ? String(localized: "No tools.") : tools.compactMap(toolLine).joined(separator: "\n"))
        }
        var actions: [AgentPanel.Action] = []
        if enabled {
            actions.append(AgentPanel.Action(id: "restart", title: String(localized: "Restart"), symbol: "arrow.clockwise"))
        }
        if status == "connected" {
            actions.append(AgentPanel.Action(id: "tools", title: String(localized: "Show Tools"), symbol: "wrench.and.screwdriver"))
        }
        return AgentPanel.Item(id: itemID("server", name), title: live?["displayName"]?.string ?? configured?["displayName"]?.string ?? name,
                               subtitle: status.map(mcpStatus), detail: detail.isEmpty ? nil : detail.joined(separator: "\n\n"),
                               badges: badges, state: enabled ? .on : .off, primaryAction: enabled ? "disable" : "enable", actions: actions)
    }

    private static func toolLine(_ tool: RuntimeJSON) -> String? {
        guard let name = tool["name"]?.string else { return nil }
        guard let description = tool["description"]?.string?.split(whereSeparator: \.isNewline).first else { return name }
        return "\(name) — \(description)"
    }

    private static func mcpStatus(_ status: String) -> String {
        switch status {
        case "connected": String(localized: "Connected")
        case "failed": String(localized: "Failed")
        case "needs-auth": String(localized: "Needs authentication")
        case "pending": String(localized: "Connecting…")
        case "disabled": String(localized: "Disabled")
        case "stopped": String(localized: "Stopped")
        default: String(localized: "Not started")
        }
    }

    static func plugins(_ list: RuntimeJSON, marketplaces: RuntimeJSON, state: CopilotRuntimePanelState) -> AgentPanel {
        let installed = (list["plugins"]?.array ?? []).compactMap(plugin)
        let markets = (marketplaces["marketplaces"]?.array ?? []).compactMap(marketplace)
        var sections: [AgentPanel.Section] = []
        if !installed.isEmpty { sections.append(AgentPanel.Section(id: "installed", title: String(localized: "Installed"), items: installed)) }
        if let name = state.marketplace {
            let installedNames = Set((list["plugins"]?.array ?? []).compactMap { $0["name"]?.string })
            let items = state.marketplacePlugins.compactMap { available($0, marketplace: name, installed: installedNames) }
            sections.append(AgentPanel.Section(id: "browse", title: String(localized: "Available in \(name)"),
                                               footer: items.isEmpty ? String(localized: "This marketplace has no plugins.") : nil, items: items))
        }
        if !markets.isEmpty { sections.append(AgentPanel.Section(id: "marketplaces", title: String(localized: "Marketplaces"), items: markets)) }
        var actions = [
            AgentPanel.Action(id: "install", title: String(localized: "Install Plugin…"), symbol: "plus",
                              input: AgentPanel.Input(title: String(localized: "Install Plugin"), placeholder: "plugin@marketplace")),
            AgentPanel.Action(id: "add-marketplace", title: String(localized: "Add Marketplace…"), symbol: "building.columns",
                              input: AgentPanel.Input(title: String(localized: "Add Marketplace"), placeholder: "owner/repo")),
            reload,
        ]
        if state.marketplace != nil {
            actions.insert(AgentPanel.Action(id: "stop-browsing", title: String(localized: "Hide Marketplace"), symbol: "xmark"), at: 0)
        }
        return AgentPanel(id: CopilotRuntimePanelKind.plugin.rawValue, title: String(localized: "Plugins"),
                          message: state.message ?? (installed.isEmpty ? String(localized: "No plugins installed.") : nil),
                          isSearchable: true, sections: sections, actions: actions)
    }

    private static func plugin(_ plugin: RuntimeJSON) -> AgentPanel.Item? {
        guard let name = plugin["name"]?.string else { return nil }
        let enabled = plugin["enabled"]?.bool ?? true
        let managed = plugin["managed"]?.bool ?? false
        var badges = [plugin["marketplace"]?.string].compactMap(\.self)
        if managed { badges.append(String(localized: "managed")) }
        var actions: [AgentPanel.Action] = []
        if !managed {
            actions.append(AgentPanel.Action(id: "update", title: String(localized: "Update"), symbol: "arrow.down.circle"))
            actions.append(AgentPanel.Action(id: "uninstall", title: String(localized: "Uninstall"), symbol: "trash", role: .destructive,
                                             confirmation: String(localized: "Uninstall the plugin \(name)?")))
        }
        return AgentPanel.Item(id: itemID("plugin", name), title: name, subtitle: plugin["version"]?.string.map { "v\($0)" },
                               detail: plugin["rootPath"]?.string, badges: badges, state: enabled ? .on : .off,
                               primaryAction: managed ? nil : (enabled ? "disable" : "enable"), actions: actions)
    }

    private static func marketplace(_ marketplace: RuntimeJSON) -> AgentPanel.Item? {
        guard let name = marketplace["name"]?.string else { return nil }
        var actions = [AgentPanel.Action(id: "browse", title: String(localized: "Browse"), symbol: "magnifyingglass")]
        var badges: [String] = []
        if marketplace["isDefault"]?.bool == true { badges.append(String(localized: "default")) }
        if marketplace["managed"]?.bool == true {
            badges.append(String(localized: "managed"))
        } else if marketplace["isDefault"]?.bool != true {
            actions.append(AgentPanel.Action(id: "remove", title: String(localized: "Remove"), symbol: "trash", role: .destructive,
                                             confirmation: String(localized: "Remove the marketplace \(name)?")))
        }
        return AgentPanel.Item(id: itemID("marketplace", name), title: name, subtitle: marketplace["source"]?.string, badges: badges, actions: actions)
    }

    private static func available(_ plugin: RuntimeJSON, marketplace: String, installed: Set<String>) -> AgentPanel.Item? {
        guard let name = plugin["name"]?.string else { return nil }
        let isInstalled = installed.contains(name)
        let actions = isInstalled ? [] : [AgentPanel.Action(id: "install", title: String(localized: "Install"), symbol: "arrow.down.circle")]
        return AgentPanel.Item(id: itemID("available", "\(name)@\(marketplace)"), title: name, subtitle: plugin["description"]?.string,
                               badges: isInstalled ? [String(localized: "installed")] : [], actions: actions)
    }

    static func agents(_ list: RuntimeJSON, current: RuntimeJSON) -> AgentPanel {
        let selected = current["agent"]?["name"]?.string
        let agents = (list["agents"]?.array ?? []).compactMap { agent -> AgentPanel.Item? in
            guard let name = agent["name"]?.string else { return nil }
            return AgentPanel.Item(id: itemID("agent", name), title: agent["displayName"]?.string ?? name, subtitle: agent["description"]?.string,
                                   detail: agent["path"]?.string, badges: [agent["source"]?.string].compactMap(\.self),
                                   state: name == selected ? .selected : .unselected, primaryAction: "select")
        }
        let standard = AgentPanel.Item(id: "default", title: String(localized: "Default"), subtitle: String(localized: "GitHub Copilot without a custom agent"),
                                       state: selected == nil ? .selected : .unselected, primaryAction: "deselect")
        return AgentPanel(id: CopilotRuntimePanelKind.agent.rawValue, title: String(localized: "Agent"),
                          message: agents.isEmpty ? String(localized: "No custom agents found. Add them to .github/agents or ~/.copilot/agents.") : nil,
                          isSearchable: agents.count > 8, sections: [AgentPanel.Section(id: "agents", items: [standard] + agents)], actions: [reload])
    }

    static func model(_ options: NativeAgentOptions) -> AgentPanel {
        let current = options.currentModel?.id
        let models = options.choices.map { model in
            AgentPanel.Item(id: itemID("model", model.id), title: model.name, subtitle: model.name == model.id ? nil : model.id,
                            state: model.id == current ? .selected : .unselected, primaryAction: "select")
        }
        var sections = [AgentPanel.Section(id: "models", title: String(localized: "Model"), items: models)]
        if !options.efforts.isEmpty {
            let efforts = options.efforts.map { effort in
                AgentPanel.Item(id: itemID("effort", effort), title: effort.capitalized,
                                state: effort == options.shownEffort ? .selected : .unselected, primaryAction: "select")
            }
            sections.append(AgentPanel.Section(id: "efforts", title: String(localized: "Reasoning Effort"), items: efforts))
        }
        return AgentPanel(id: CopilotRuntimePanelKind.model.rawValue, title: String(localized: "Model"),
                          message: models.isEmpty ? String(localized: "No models are available.") : nil,
                          isSearchable: models.count > 8, sections: sections)
    }

    static func contextParameters(model: String?, in list: RuntimeJSON) -> [String: RuntimeJSON]? {
        guard let model, let entry = (list["models"]?.array ?? []).first(where: { $0["id"]?.string == model }),
              let limits = entry["capabilities"]?["limits"],
              let prompt = limits["max_prompt_tokens"]?.int ?? limits["max_context_window_tokens"]?.int else { return nil }
        let output = limits["max_output_tokens"]?.int ?? limits["max_non_streaming_output_tokens"]?.int ?? 0
        return ["promptTokenLimit": .number(Double(prompt)), "outputTokenLimit": .number(Double(output)), "selectedModel": .string(model)]
    }

    static func context(_ result: RuntimeJSON?, fallback: String?) -> AgentPanel {
        let panel = AgentPanel(id: CopilotRuntimePanelKind.context.rawValue, title: String(localized: "Context"), actions: [refresh])
        guard let info = result?["contextInfo"], info.object != nil else {
            var empty = panel
            empty.message = fallback ?? String(localized: "Context information is not available yet. Send a message first.")
            empty.isMonospaced = fallback != nil
            return empty
        }
        let total = info["totalTokens"]?.int ?? 0
        let limit = info["limit"]?.int ?? info["promptTokenLimit"]?.int ?? 0
        let parts: [(String, String, String)] = [
            ("system", String(localized: "System prompt"), "systemTokens"),
            ("tools", String(localized: "Tool definitions"), "toolDefinitionsTokens"),
            ("mcp", String(localized: "MCP tools"), "mcpToolsTokens"),
            ("conversation", String(localized: "Conversation"), "conversationTokens"),
            ("buffer", String(localized: "Reserved buffer"), "bufferTokens"),
        ]
        let items = parts.map { id, title, key in
            AgentPanel.Item(id: id, title: title, subtitle: tokens(info[key]?.int ?? 0, of: limit))
        }
        var detail = [AgentPanel.Item(id: "total", title: String(localized: "Total"), subtitle: tokens(total, of: limit))]
        if let threshold = info["compactionThreshold"]?.int {
            detail.append(AgentPanel.Item(id: "compaction", title: String(localized: "Compaction threshold"), subtitle: tokens(threshold, of: limit)))
        }
        var filled = panel
        filled.message = "\(info["displayModelName"]?.string ?? info["modelName"]?.string ?? "") · \(tokens(total, of: limit))"
        filled.sections = [AgentPanel.Section(id: "breakdown", title: String(localized: "Breakdown"), items: items),
                           AgentPanel.Section(id: "window", title: String(localized: "Context Window"), items: detail)]
        return filled
    }

    private static func tokens(_ count: Int, of limit: Int) -> String {
        guard limit > 0 else { return String(localized: "\(count) tokens") }
        let percent = Int((Double(count) / Double(limit) * 100).rounded())
        return String(localized: "\(count) of \(limit) tokens (\(percent)%)")
    }

    static func usage(_ metrics: RuntimeJSON, quota: RuntimeJSON?) -> AgentPanel {
        let changes = metrics["codeChanges"]
        let added = changes?["linesAdded"]?.int ?? 0
        let removed = changes?["linesRemoved"]?.int ?? 0
        let files = changes?["filesModifiedCount"]?.int ?? 0
        let seconds = (metrics["totalApiDurationMs"]?.int ?? 0) / 1000
        var session = [
            AgentPanel.Item(id: "requests", title: String(localized: "Requests"), subtitle: "\(metrics["totalUserRequests"]?.int ?? 0)"),
            AgentPanel.Item(id: "premium", title: String(localized: "Premium requests"), subtitle: decimal(metrics["totalPremiumRequestCost"]?.number ?? 0)),
            AgentPanel.Item(id: "duration", title: String(localized: "API time"), subtitle: "\(seconds)s"),
            AgentPanel.Item(id: "changes", title: String(localized: "Code changes"),
                            subtitle: String(localized: "+\(added) −\(removed) in \(files) files")),
        ]
        if let model = metrics["currentModel"]?.string { session.append(AgentPanel.Item(id: "model", title: String(localized: "Model"), subtitle: model)) }
        var sections = [AgentPanel.Section(id: "session", title: String(localized: "Session"), items: session)]
        let models = (metrics["modelMetrics"]?.object ?? [:]).sorted { $0.key < $1.key }.map { name, metric in
            AgentPanel.Item(id: itemID("model", name), title: name, subtitle: modelUsage(metric))
        }
        if !models.isEmpty { sections.append(AgentPanel.Section(id: "models", title: String(localized: "Models"), items: models)) }
        let quotas = (quota?["snapshots"]?.object ?? [:]).sorted { $0.key < $1.key }.map { name, snapshot in
            AgentPanel.Item(id: itemID("quota", name), title: quotaTitle(name), subtitle: quotaLine(snapshot))
        }
        if !quotas.isEmpty {
            sections.append(AgentPanel.Section(id: "quota", title: String(localized: "Quota"), footer: quota?["planTier"]?.string.map { tier in String(localized: "Plan: \(tier)") },
                                               items: quotas))
        }
        return AgentPanel(id: CopilotRuntimePanelKind.usage.rawValue, title: String(localized: "Usage"), sections: sections, actions: [refresh])
    }

    private static func modelUsage(_ metric: RuntimeJSON) -> String {
        let requests = metric["requests"]?["count"]?.int ?? 0
        let input = metric["usage"]?["inputTokens"]?.int ?? 0
        let output = metric["usage"]?["outputTokens"]?.int ?? 0
        return String(localized: "\(requests) requests · \(input) in · \(output) out")
    }

    private static func quotaTitle(_ name: String) -> String {
        switch name {
        case "premium_interactions": String(localized: "Premium requests")
        case "chat": String(localized: "Chat")
        case "completions": String(localized: "Completions")
        default: name.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func quotaLine(_ snapshot: RuntimeJSON) -> String {
        if snapshot["isUnlimitedEntitlement"]?.bool == true { return String(localized: "Unlimited") }
        let used = decimal(snapshot["usedRequests"]?.number ?? 0)
        let total = decimal(snapshot["entitlementRequests"]?.number ?? 0)
        let remaining = Int((snapshot["remainingPercentage"]?.number ?? 0).rounded())
        return String(localized: "\(used) of \(total) used · \(remaining)% left")
    }

    private static func decimal(_ value: Double) -> String {
        value.rounded() == value ? "\(Int(value))" : String(format: "%.2f", value)
    }

    static func tasks(_ list: RuntimeJSON, schedules: RuntimeJSON?) -> AgentPanel {
        let tasks = (list["tasks"]?.array ?? []).compactMap(task)
        let scheduled = (schedules?["entries"]?.array ?? []).compactMap(schedule)
        var sections: [AgentPanel.Section] = []
        if !tasks.isEmpty { sections.append(AgentPanel.Section(id: "tasks", title: String(localized: "Background Tasks"), items: tasks)) }
        if !scheduled.isEmpty { sections.append(AgentPanel.Section(id: "schedules", title: String(localized: "Scheduled Prompts"), items: scheduled)) }
        return AgentPanel(id: CopilotRuntimePanelKind.tasks.rawValue, title: String(localized: "Tasks"),
                          message: sections.isEmpty ? String(localized: "No background tasks or scheduled prompts.") : nil,
                          sections: sections, actions: [refresh])
    }

    private static func task(_ task: RuntimeJSON) -> AgentPanel.Item? {
        guard let id = task["id"]?.string else { return nil }
        let status = task["status"]?.string ?? ""
        let state: AgentPanel.Item.State? = switch status {
        case "running": .running
        case "failed", "orphaned": .failed
        case "cancelled": .disabled
        default: nil
        }
        let kind = task["type"]?.string == "shell" ? String(localized: "Shell") : task["agentType"]?.string ?? String(localized: "Agent")
        let detail = [task["command"]?.string, task["prompt"]?.string, task["latestResponse"]?.string, task["error"]?.string]
            .compactMap(\.self).filter { !$0.isEmpty }
        var actions: [AgentPanel.Action] = []
        if ["running", "idle"].contains(status), task["canCancel"]?.bool != false {
            actions.append(AgentPanel.Action(id: "cancel", title: String(localized: "Cancel Task"), symbol: "stop.circle", role: .destructive))
        }
        if ["completed", "failed", "cancelled", "orphaned"].contains(status) {
            actions.append(AgentPanel.Action(id: "remove", title: String(localized: "Remove"), symbol: "trash"))
        }
        return AgentPanel.Item(id: itemID("task", id), title: task["displayName"]?.string ?? task["description"]?.string ?? id,
                               subtitle: "\(kind) · \(status)", detail: detail.isEmpty ? nil : detail.joined(separator: "\n\n"),
                               state: state, actions: actions)
    }

    private static func schedule(_ entry: RuntimeJSON) -> AgentPanel.Item? {
        guard let id = entry["id"]?.int else { return nil }
        let recurring = entry["recurring"]?.bool == true
        let next = entry["nextRunAt"]?.string ?? ""
        return AgentPanel.Item(id: itemID("schedule", "\(id)"), title: entry["displayPrompt"]?.string ?? entry["prompt"]?.string ?? "\(id)",
                               subtitle: recurring ? String(localized: "Recurring · next run \(next)") : String(localized: "Once · runs \(next)"),
                               detail: entry["prompt"]?.string,
                               actions: [AgentPanel.Action(id: "stop", title: String(localized: "Stop"), symbol: "stop.circle", role: .destructive)])
    }

    static func instructions(_ result: RuntimeJSON) -> AgentPanel {
        let items = (result["sources"]?.array ?? []).compactMap { source -> AgentPanel.Item? in
            guard let id = source["id"]?.string else { return nil }
            var badges = [source["location"]?.string, source["type"]?.string].compactMap(\.self)
            if let globs = source["applyTo"]?.array?.compactMap(\.string), !globs.isEmpty { badges.append(globs.joined(separator: ", ")) }
            return AgentPanel.Item(id: itemID("instruction", id), title: source["label"]?.string ?? id, subtitle: source["sourcePath"]?.string,
                                   detail: source["content"]?.string.map { String($0.prefix(8_000)) }, badges: badges)
        }
        return AgentPanel(id: CopilotRuntimePanelKind.instructions.rawValue, title: String(localized: "Instructions"),
                          message: items.isEmpty ? String(localized: "No custom instructions loaded.") : nil,
                          isSearchable: items.count > 8, sections: items.isEmpty ? [] : [AgentPanel.Section(id: "sources", items: items)],
                          actions: [reload])
    }

    static func languageServers(_ result: RuntimeJSON) -> AgentPanel {
        let items = (result["configs"]?.array ?? []).compactMap { server -> AgentPanel.Item? in
            guard let id = server["id"]?.string else { return nil }
            let enabled = server["disabled"]?.bool != true
            let extensions = (server["fileExtensions"]?.object ?? [:]).keys.sorted().joined(separator: " ")
            return AgentPanel.Item(id: itemID("lsp", id), title: id, subtitle: extensions.isEmpty ? nil : extensions,
                                   detail: server["launchDescription"]?.string, badges: [server["sourcePlugin"]?.string].compactMap(\.self),
                                   state: enabled ? .on : .off, primaryAction: enabled ? "disable" : "enable")
        }
        let warnings = ((result["warnings"]?.array ?? []) + (result["pluginWarnings"]?.array ?? [])).compactMap(\.string)
        let footer = warnings.isEmpty ? result["userConfigPath"]?.string : warnings.joined(separator: "\n")
        return AgentPanel(id: CopilotRuntimePanelKind.lsp.rawValue, title: String(localized: "Language Servers"),
                          message: items.isEmpty ? String(localized: "No language servers configured.") : nil,
                          sections: [AgentPanel.Section(id: "servers", footer: footer, items: items)], actions: [reload])
    }

    static func session(id: String, directory: String?, name: RuntimeJSON, plan: RuntimeJSON?) -> AgentPanel {
        let title = name["name"]?.string
        var items = [
            AgentPanel.Item(id: "name", title: String(localized: "Name"), subtitle: title ?? String(localized: "Untitled"),
                            actions: [AgentPanel.Action(id: "rename", title: String(localized: "Rename…"), symbol: "pencil",
                                                        input: AgentPanel.Input(title: String(localized: "Rename Session"), initial: title ?? ""))]),
            AgentPanel.Item(id: "id", title: String(localized: "Session ID"), subtitle: id),
        ]
        if let directory { items.append(AgentPanel.Item(id: "directory", title: String(localized: "Working directory"), subtitle: directory)) }
        if plan?["exists"]?.bool == true {
            items.append(AgentPanel.Item(id: "plan", title: String(localized: "Plan"), subtitle: plan?["path"]?.string, detail: plan?["content"]?.string))
        }
        return AgentPanel(id: CopilotRuntimePanelKind.session.rawValue, title: String(localized: "Session"),
                          sections: [AgentPanel.Section(id: "session", items: items)])
    }

    static func permissions(mode: RuntimeJSON, allowAll: RuntimeJSON?, paths: RuntimeJSON?) -> AgentPanel {
        let policy = switch mode["mode"]?.string {
        case "allow-all": String(localized: "Allow all")
        case "assisted": String(localized: "Assisted")
        default: String(localized: "Manual approval")
        }
        let active = allowAll?["active"]?.bool == true
        let policyItems = [
            AgentPanel.Item(id: "mode", title: String(localized: "Permission mode"), subtitle: policy),
            AgentPanel.Item(id: "allow-all", title: String(localized: "Allow all tools"), subtitle: active ? String(localized: "On") : String(localized: "Off")),
        ]
        var sections = [AgentPanel.Section(id: "policy", title: String(localized: "Policy"),
                                           footer: String(localized: "Heka asks you to approve each request. Change the policy from Copilot’s own terminal interface."),
                                           items: policyItems)]
        let primary = paths?["primary"]?.string
        let directories = (paths?["directories"]?.array ?? []).compactMap(\.string).map { path in
            AgentPanel.Item(id: itemID("directory", path), title: path, badges: path == primary ? [String(localized: "primary")] : [])
        }
        if !directories.isEmpty { sections.append(AgentPanel.Section(id: "directories", title: String(localized: "Allowed Directories"), items: directories)) }
        let approved = (paths?["sessionApprovedPaths"]?.array ?? []).compactMap { $0.string ?? $0["path"]?.string }.map { path in
            AgentPanel.Item(id: itemID("approved", path), title: path)
        }
        if !approved.isEmpty { sections.append(AgentPanel.Section(id: "approved", title: String(localized: "Approved This Session"), items: approved)) }
        let reset = AgentPanel.Action(id: "reset", title: String(localized: "Reset Session Approvals"), symbol: "arrow.uturn.backward", role: .destructive,
                                      confirmation: String(localized: "Copilot will ask again for every tool and path approved during this session."))
        return AgentPanel(id: CopilotRuntimePanelKind.permissions.rawValue, title: String(localized: "Permissions"), sections: sections, actions: [reset])
    }

    static func subcommands(_ result: RuntimeJSON, panelID: String, state: CopilotRuntimePanelState) -> AgentPanel {
        let options = result["options"]?.array ?? []
        var groups: [String] = []
        for option in options {
            let group = option["group"]?.string ?? ""
            if !groups.contains(group) { groups.append(group) }
        }
        let sections = groups.enumerated().map { index, group in
            AgentPanel.Section(id: "group-\(index)", title: group.isEmpty ? nil : group,
                               items: options.filter { ($0["group"]?.string ?? "") == group }.compactMap(subcommand))
        }
        return AgentPanel(id: panelID, title: result["title"]?.string ?? panelID, message: state.message, isMonospaced: state.message != nil,
                          sections: sections)
    }

    private static func subcommand(_ option: RuntimeJSON) -> AgentPanel.Item? {
        guard let name = option["name"]?.string else { return nil }
        return AgentPanel.Item(id: itemID("option", name), title: name, subtitle: option["description"]?.string, primaryAction: "run",
                               actions: [AgentPanel.Action(id: "run-with", title: String(localized: "Run With Arguments…"), symbol: "text.cursor",
                                                           input: AgentPanel.Input(title: name, placeholder: String(localized: "Arguments")))])
    }

    static func readable(_ message: String) -> String {
        guard message.hasPrefix("Request "), let range = message.range(of: " failed with message: ") else { return message }
        return String(message[range.upperBound...])
    }

    static func notice(from result: RuntimeJSON) -> String? {
        let lines = ["postInstallMessage", "deprecationWarning", "message", "warning"].compactMap { result[$0]?.string }
            + ["warnings", "errors", "deprecationWarnings"].flatMap { result[$0]?.array?.compactMap(\.string) ?? [] }
        if result["removed"]?.bool == false, let dependents = result["dependentPlugins"]?.array?.compactMap(\.string), !dependents.isEmpty {
            let names = dependents.joined(separator: ", ")
            return String(localized: "Not removed: these plugins depend on it: \(names)")
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static let reload = AgentPanel.Action(id: "reload", title: String(localized: "Reload"), symbol: "arrow.clockwise")
    private static let refresh = AgentPanel.Action(id: "refresh", title: String(localized: "Refresh"), symbol: "arrow.clockwise")
    private static let addSkill = AgentPanel.Action(id: "add", title: String(localized: "Add Skill…"), symbol: "plus",
                                                    input: AgentPanel.Input(title: String(localized: "Add Skill"),
                                                                            placeholder: String(localized: "File, URL or directory")))
}

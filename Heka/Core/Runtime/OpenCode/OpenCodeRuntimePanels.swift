import Foundation

enum OpenCodeRuntimePanel: String, CaseIterable, Sendable {
    case agents, models, variants, skills, mcps, plugins, permissions, timeline, undo, redo, diff, rename, usage, stats, status, reload, btw

    static let aliases: [String: OpenCodeRuntimePanel] = ["mcp": .mcps, "thinking": .variants, "effort": .variants]

    init?(command: String) {
        guard let panel = OpenCodeRuntimePanel(rawValue: command) ?? Self.aliases[command] else { return nil }
        self = panel
    }

    var summary: String {
        switch self {
        case .agents: String(localized: "Switch agent")
        case .models: String(localized: "Switch model")
        case .variants: String(localized: "Switch model variant")
        case .skills: String(localized: "Browse and use skills")
        case .mcps: String(localized: "Connect or disconnect MCP servers")
        case .plugins: String(localized: "Show plugins and update them")
        case .permissions: String(localized: "Review and revoke allowed permissions")
        case .timeline: String(localized: "Jump back to a message")
        case .undo: String(localized: "Undo the previous message")
        case .redo: String(localized: "Redo the undone messages")
        case .diff: String(localized: "Show the files this session changed")
        case .rename: String(localized: "Rename the session")
        case .usage: String(localized: "View usage and limits")
        case .stats: String(localized: "Usage statistics")
        case .status: String(localized: "View status")
        case .reload: String(localized: "Reload configuration")
        case .btw: String(localized: "Ask a side question")
        }
    }

    var command: NativeAgentCommand {
        NativeAgentCommand(name: rawValue, summary: summary, argument: argument, opensPanel: true)
    }

    private var argument: String? {
        switch self {
        case .rename: String(localized: "title")
        case .btw: String(localized: "question")
        default: nil
        }
    }

    static let compact = NativeAgentCommand(name: "compact", summary: String(localized: "Compact the session"))

    static func builtinCommands(excluding taken: Set<String>) -> [NativeAgentCommand] {
        (allCases.map(\.command) + [compact]).filter { !taken.contains($0.name) }
    }
}

enum OpenCodeRuntimePanels {
    static let defaultVariant = OpenCodeRuntimeOptions.defaultVariant
    static let detailLimit = 8_000

    static func agents(_ list: RuntimeJSON?, current: String?, id: String = OpenCodeRuntimePanel.agents.rawValue) -> AgentPanel {
        let visible = (list?["data"]?.array ?? []).filter { $0["hidden"]?.bool != true && $0["id"]?.string != nil }
        let primary = visible.filter { $0["mode"]?.string != "subagent" }
        let selected = current ?? primary.first?["id"]?.string
        let primaryItems = primary.compactMap { agent -> AgentPanel.Item? in
            guard let agentID = agent["id"]?.string else { return nil }
            return AgentPanel.Item(id: agentID, title: agent["name"]?.string ?? agentID, subtitle: agent["description"]?.string,
                                   state: agentID == selected ? .selected : .unselected, primaryAction: "select")
        }
        let subagentItems = visible.filter { $0["mode"]?.string == "subagent" }.compactMap { agent -> AgentPanel.Item? in
            guard let agentID = agent["id"]?.string else { return nil }
            return AgentPanel.Item(id: agentID, title: agent["name"]?.string ?? agentID, subtitle: agent["description"]?.string,
                                   badges: [String(localized: "subagent")])
        }
        var sections = [AgentPanel.Section(id: "primary", items: primaryItems)]
        if !subagentItems.isEmpty {
            sections.append(AgentPanel.Section(id: "subagents", title: String(localized: "Subagents"),
                                               footer: String(localized: "The agent calls subagents on its own; mention one with @ in a message."),
                                               items: subagentItems))
        }
        return AgentPanel(id: id, title: String(localized: "Agents"), sections: sections)
    }

    static func models(_ options: NativeAgentOptions, id: String = OpenCodeRuntimePanel.models.rawValue) -> AgentPanel {
        let selected = options.currentModel?.id
        var order: [String] = []
        var groups: [String: [AgentPanel.Item]] = [:]
        for model in options.choices {
            let provider = model.id.split(separator: "/", maxSplits: 1).first.map(String.init) ?? model.id
            if groups[provider] == nil { order.append(provider) }
            var badges = model.isDefault ? [String(localized: "default")] : []
            if !model.efforts.isEmpty { badges.append(String(localized: "variants")) }
            groups[provider, default: []].append(AgentPanel.Item(id: model.id, title: model.name, subtitle: model.id, badges: badges,
                                                                 state: model.id == selected ? .selected : .unselected, primaryAction: "select"))
        }
        let sections = order.map { AgentPanel.Section(id: $0, title: $0, items: groups[$0] ?? []) }
        let message = sections.isEmpty ? String(localized: "OpenCode has not listed any model yet.") : nil
        return AgentPanel(id: id, title: String(localized: "Models"), message: message, isSearchable: true, sections: sections)
    }

    static func variants(_ options: NativeAgentOptions, id: String = OpenCodeRuntimePanel.variants.rawValue) -> AgentPanel {
        guard let model = options.currentModel, !model.efforts.isEmpty else {
            return AgentPanel(id: id, title: String(localized: "Variants"), message: String(localized: "The current model does not support any variants."))
        }
        let selected = options.effort ?? defaultVariant
        let items = ([defaultVariant] + model.efforts).map { variant in
            AgentPanel.Item(id: variant, title: variant == defaultVariant ? String(localized: "Default") : variant,
                            state: variant == selected ? .selected : .unselected, primaryAction: "select")
        }
        return AgentPanel(id: id, title: String(localized: "Variants"), sections: [AgentPanel.Section(id: "variants", title: model.name, items: items)])
    }

    static func skills(_ list: RuntimeJSON?, usable: Set<String>, id: String = OpenCodeRuntimePanel.skills.rawValue) -> AgentPanel {
        let items = (list?["data"]?.array ?? []).compactMap { skill -> AgentPanel.Item? in
            guard let skillID = skill["id"]?.string, let name = skill["name"]?.string else { return nil }
            let path = skill["path"]?.string ?? ""
            let content = skill["content"]?.string ?? ""
            let detail = [path, String(content.prefix(detailLimit))].filter { !$0.isEmpty }.joined(separator: "\n\n")
            let canUse = usable.contains(name)
            let use = AgentPanel.Action(id: "use", title: String(localized: "Use"), symbol: "arrow.up.circle",
                                        input: AgentPanel.Input(title: String(localized: "Use \(name)"),
                                                                placeholder: String(localized: "What should the agent do?"), isMultiline: true))
            var badges = [skillSource(path)]
            if skill["autoinvoke"]?.bool == false { badges.append(String(localized: "manual")) }
            return AgentPanel.Item(id: skillID, title: name, subtitle: skill["description"]?.string, detail: detail.isEmpty ? nil : detail,
                                   badges: badges, primaryAction: canUse ? "use" : nil, actions: canUse ? [use] : [])
        }
        let message = items.isEmpty ? String(localized: "No skills are available in this folder.") : nil
        return AgentPanel(id: id, title: String(localized: "Skills"), message: message, isSearchable: items.count > 6,
                          sections: [AgentPanel.Section(id: "skills", items: items)])
    }

    static func skillSource(_ path: String) -> String {
        if path.hasPrefix("skill://") { return String(localized: "builtin") }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home + "/.config/") || path.hasPrefix(home + "/.agents/") || path.hasPrefix(home + "/.claude/") {
            return String(localized: "user")
        }
        return String(localized: "project")
    }

    static func mcps(_ list: RuntimeJSON?, id: String = OpenCodeRuntimePanel.mcps.rawValue) -> AgentPanel {
        let items = (list?["data"]?.array ?? []).compactMap(mcpItem)
        let message = items.isEmpty ? String(localized: "No MCP servers are configured. Add them under mcp.servers in opencode.json.") : nil
        let footer = String(localized: "Changes last until OpenCode restarts. Set “disabled” in opencode.json to keep a server off.")
        return AgentPanel(id: id, title: String(localized: "MCP Servers"), message: message,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "servers", footer: footer, items: items)])
    }

    private static func mcpItem(_ server: RuntimeJSON) -> AgentPanel.Item? {
        guard let name = server["name"]?.string else { return nil }
        let error = server["status"]?["error"]?.string
        let title = server["title"]?.string ?? name
        let reconnect = AgentPanel.Action(id: "reconnect", title: String(localized: "Reconnect"), symbol: "arrow.clockwise")
        let retry = AgentPanel.Action(id: "connect", title: String(localized: "Retry"), symbol: "arrow.clockwise")
        switch server["status"]?["status"]?.string {
        case "connected":
            return AgentPanel.Item(id: name, title: title, subtitle: String(localized: "Connected"), state: .on, primaryAction: "disconnect",
                                   actions: [reconnect])
        case "pending":
            return AgentPanel.Item(id: name, title: title, subtitle: String(localized: "Connecting…"), state: .running)
        case "failed":
            return AgentPanel.Item(id: name, title: title, subtitle: String(localized: "Failed"), detail: error, state: .failed, actions: [retry])
        case "needs_auth":
            let detail = [error, String(localized: "Sign in from OpenCode’s own terminal with /mcps.")].compactMap { $0 }.joined(separator: "\n\n")
            return AgentPanel.Item(id: name, title: title, subtitle: String(localized: "Needs sign-in"), detail: detail, state: .failed)
        default:
            return AgentPanel.Item(id: name, title: title, subtitle: String(localized: "Disconnected"), state: .off, primaryAction: "connect")
        }
    }

    static func plugins(_ list: RuntimeJSON?, id: String = OpenCodeRuntimePanel.plugins.rawValue) -> AgentPanel {
        let items = (list?["data"]?.array ?? []).compactMap(pluginItem)
        let installed = items.filter { !$0.badges.contains("builtin") }
        let builtin = items.filter { $0.badges.contains("builtin") }
        var sections: [AgentPanel.Section] = []
        if !installed.isEmpty { sections.append(AgentPanel.Section(id: "installed", items: installed)) }
        if !builtin.isEmpty { sections.append(AgentPanel.Section(id: "builtin", title: String(localized: "Built-in"), items: builtin)) }
        let message = items.isEmpty ? String(localized: "No plugins are enabled in this folder.") : nil
        let check = AgentPanel.Action(id: "check", title: String(localized: "Check for Updates"), symbol: "arrow.triangle.2.circlepath")
        let hasPackages = items.contains { $0.badges.contains("package") }
        return AgentPanel(id: id, title: String(localized: "Plugins"), message: message, isSearchable: items.count > 8, sections: sections,
                          actions: hasPackages ? [check] : [])
    }

    static func pluginKey(_ plugin: RuntimeJSON) -> String? {
        plugin["id"]?.string ?? plugin["source"]?["target"]?.string ?? plugin["source"]?["path"]?.string
    }

    private static func pluginItem(_ plugin: RuntimeJSON) -> AgentPanel.Item? {
        guard let key = pluginKey(plugin) else { return nil }
        let source = plugin["source"]
        let kind = source?["type"]?.string ?? "sdk"
        var badges = [kind]
        badges += ["server", "tui", "rpc", "gui"].filter { plugin["features"]?[$0]?.bool == true }
        var subtitle = source?["target"]?.string ?? source?["path"]?.string
        if let version = source?["version"]?.string { subtitle = [subtitle, version].compactMap { $0 }.joined(separator: " · ") }
        var actions: [AgentPanel.Action] = []
        if source?["outdated"]?.bool == true {
            badges.append(String(localized: "update available"))
            if let target = source?["target"]?.string, source?["updating"]?.bool != true {
                actions.append(AgentPanel.Action(id: "update", title: String(localized: "Update \(target)"), symbol: "arrow.down.circle"))
            }
        }
        if source?["updating"]?.bool == true { badges.append(String(localized: "updating")) }
        let failed = plugin["state"]?["status"]?.string == "failed"
        return AgentPanel.Item(id: key, title: key, subtitle: subtitle, detail: failed ? plugin["state"]?["error"]?.string : nil, badges: badges,
                               state: failed ? .failed : nil, actions: actions)
    }

    static func ruleID(_ rule: RuntimeJSON) -> String {
        [rule["effect"]?.string ?? "", rule["action"]?.string ?? "", rule["resource"]?.string ?? ""].joined(separator: "\u{1F}")
    }

    static func isRevocable(_ rule: RuntimeJSON) -> Bool {
        rule["effect"]?.string == "allow" && rule != OpenCodeRuntimeApprovalPolicy.allowEverything
    }

    static func permissions(session: RuntimeJSON?, saved: RuntimeJSON?, id: String = OpenCodeRuntimePanel.permissions.rawValue) -> AgentPanel {
        let revoke = AgentPanel.Action(id: "revoke", title: String(localized: "Revoke"), symbol: "xmark.circle", role: .destructive,
                                       confirmation: String(localized: "OpenCode will ask again before using this permission."))
        let rules = session?["data"]?["permissions"]?.array ?? []
        let sessionItems = rules.map { rule in
            let effect = rule["effect"]?.string ?? ""
            var badges = [effect]
            if rule == OpenCodeRuntimeApprovalPolicy.allowEverything { badges.append(String(localized: "skip permissions")) }
            return AgentPanel.Item(id: "session:" + ruleID(rule), title: rule["action"]?.string ?? "", subtitle: rule["resource"]?.string,
                                   badges: badges, actions: isRevocable(rule) ? [revoke] : [])
        }
        let savedItems = (saved?["data"]?.array ?? []).compactMap { entry -> AgentPanel.Item? in
            guard let savedID = entry["id"]?.string else { return nil }
            return AgentPanel.Item(id: "saved:" + savedID, title: entry["action"]?.string ?? "", subtitle: entry["resource"]?.string,
                                   badges: [String(localized: "always")], actions: [revoke])
        }
        var sections: [AgentPanel.Section] = []
        if !sessionItems.isEmpty {
            sections.append(AgentPanel.Section(id: "session", title: String(localized: "This Session"),
                                               footer: String(localized: "Rules that ask or deny stay as they are."), items: sessionItems))
        }
        if !savedItems.isEmpty {
            sections.append(AgentPanel.Section(id: "saved", title: String(localized: "Always Allowed in This Project"), items: savedItems))
        }
        let message = sections.isEmpty ? String(localized: "No permission was granted beyond OpenCode’s defaults.") : nil
        return AgentPanel(id: id, title: String(localized: "Permissions"), message: message, sections: sections)
    }

    static func userMessages(_ messages: [RuntimeJSON]) -> [RuntimeJSON] {
        messages.filter { $0["type"]?.string == "user" && !($0["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func revertBoundary(_ session: RuntimeJSON?) -> String? {
        session?["data"]?["revert"]?["messageID"]?.string
    }

    static func undoTarget(_ messages: [RuntimeJSON], boundary: String?) -> String? {
        let visible = boundary.flatMap { id in messages.firstIndex { $0["id"]?.string == id } }.map { Array(messages[..<$0]) } ?? messages
        return userMessages(visible).last?["id"]?.string
    }

    static func timeline(_ messages: [RuntimeJSON], session: RuntimeJSON?, id: String = OpenCodeRuntimePanel.timeline.rawValue,
                         notice: String? = nil) -> AgentPanel {
        let boundary = revertBoundary(session)
        let boundaryIndex = boundary.flatMap { id in messages.firstIndex { $0["id"]?.string == id } }
        let revert = AgentPanel.Action(id: "revert", title: String(localized: "Undo to Here"), symbol: "arrow.uturn.backward",
                                       confirmation: String(localized: "This message and everything after it leave the agent’s context, and their file changes are undone. Redo brings them back until you send a new message."))
        let items = messages.enumerated().compactMap { index, message -> AgentPanel.Item? in
            guard message["type"]?.string == "user", let messageID = message["id"]?.string else { return nil }
            let text = (message["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let firstLine = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
            let undone = boundaryIndex.map { index >= $0 } ?? false
            let time = message["time"]?["created"]?.number.map { Date(timeIntervalSince1970: $0 / 1000).formatted(date: .abbreviated, time: .shortened) }
            return AgentPanel.Item(id: messageID, title: String(firstLine.prefix(160)), subtitle: time,
                                   detail: firstLine.count < text.count ? text : nil, badges: undone ? [String(localized: "undone")] : [],
                                   actions: undone ? [] : [revert])
        }
        var actions: [AgentPanel.Action] = []
        if undoTarget(messages, boundary: boundary) != nil {
            actions.append(AgentPanel.Action(id: "undo", title: String(localized: "Undo"), symbol: "arrow.uturn.backward"))
        }
        if boundary != nil { actions.append(AgentPanel.Action(id: "redo", title: String(localized: "Redo"), symbol: "arrow.uturn.forward")) }
        let state = boundary == nil ? nil : String(localized: "Undone messages stay out of the agent’s context. Sending a new message makes it permanent; Redo brings them back.")
        let message = [notice, state, items.isEmpty ? String(localized: "No message has been sent yet.") : nil].compactMap { $0 }.joined(separator: "\n\n")
        let title = switch OpenCodeRuntimePanel(rawValue: id) {
        case .undo: String(localized: "Undo")
        case .redo: String(localized: "Redo")
        default: String(localized: "Timeline")
        }
        return AgentPanel(id: id, title: title, message: message.isEmpty ? nil : message, isSearchable: items.count > 8,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "messages", items: items)], actions: actions)
    }

    static func diff(_ files: RuntimeJSON?, id: String = OpenCodeRuntimePanel.diff.rawValue) -> AgentPanel {
        let items = (files?["data"]?.array ?? []).compactMap { file -> AgentPanel.Item? in
            guard let path = file["file"]?.string else { return nil }
            let status = file["status"]?.string ?? "modified"
            let patch = file["patch"]?.string ?? ""
            return AgentPanel.Item(id: path, title: path,
                                   subtitle: "+\(file["additions"]?.int ?? 0) −\(file["deletions"]?.int ?? 0)",
                                   detail: patch.isEmpty ? nil : String(patch.prefix(detailLimit)),
                                   badges: [status])
        }
        let message = items.isEmpty ? String(localized: "This session has not changed any file.") : nil
        return AgentPanel(id: id, title: String(localized: "Changes"), message: message, isSearchable: items.count > 8,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "files", items: items)])
    }

    static func rename(_ session: RuntimeJSON?, id: String = OpenCodeRuntimePanel.rename.rawValue) -> AgentPanel {
        let title = session?["data"]?["title"]?.string ?? ""
        let rename = AgentPanel.Action(id: "rename", title: String(localized: "Rename"), symbol: "pencil",
                                       input: AgentPanel.Input(title: String(localized: "Rename Session"),
                                                               placeholder: String(localized: "Session title"), initial: title))
        let item = AgentPanel.Item(id: "title", title: title.isEmpty ? String(localized: "Untitled session") : title,
                                   subtitle: String(localized: "Title"), primaryAction: "rename", actions: [rename])
        return AgentPanel(id: id, title: String(localized: "Session"), sections: [AgentPanel.Section(id: "session", items: [item])])
    }

    static func usage(session: RuntimeJSON?, model: RuntimeJSON?, limits: RuntimeJSON?, id: String = OpenCodeRuntimePanel.usage.rawValue) -> AgentPanel {
        let data = session?["data"]
        let tokens = data?["tokens"]
        var items = [
            stat("input", String(localized: "Input tokens"), tokens?["input"]),
            stat("output", String(localized: "Output tokens"), tokens?["output"]),
            stat("reasoning", String(localized: "Reasoning tokens"), tokens?["reasoning"]),
            stat("cache-read", String(localized: "Cache read"), tokens?["cache"]?["read"]),
            stat("cache-write", String(localized: "Cache write"), tokens?["cache"]?["write"]),
            AgentPanel.Item(id: "cost", title: String(localized: "Cost"), subtitle: cost(data?["cost"]?.number ?? 0))
        ]
        if let window = model?["limit"]?["context"]?.number {
            items.append(AgentPanel.Item(id: "context", title: String(localized: "Context window"),
                                         subtitle: String(localized: "\(Int(window).formatted()) tokens"),
                                         badges: [model?["name"]?.string].compactMap { $0 }))
        }
        var sections = [AgentPanel.Section(id: "session", title: String(localized: "This Session"), items: items)]
        if let console = limits?["data"], console != .null { sections += consoleSections(console) } else {
            sections[0].footer = String(localized: "Sign in to OpenCode Console in OpenCode’s terminal to see your plan limits.")
        }
        return AgentPanel(id: id, title: String(localized: "Usage"), sections: sections)
    }

    private static func consoleSections(_ console: RuntimeJSON) -> [AgentPanel.Section] {
        var sections: [AgentPanel.Section] = []
        let windows: [(String, String)] = [("rolling", String(localized: "Rolling")), ("weekly", String(localized: "Weekly")),
                                           ("monthly", String(localized: "Monthly"))]
        let go = windows.compactMap { key, title -> AgentPanel.Item? in
            guard let window = console["go"]?[key], let percent = window["percent"]?.number else { return nil }
            let limited = window["limited"]?.bool == true
            return AgentPanel.Item(id: "go-" + key, title: title, subtitle: resets(percent: percent, at: window["resetsAt"]?.number),
                                   badges: limited ? [String(localized: "limit reached")] : [], state: limited ? .failed : nil)
        }
        if !go.isEmpty { sections.append(AgentPanel.Section(id: "go", title: String(localized: "OpenCode Go"), items: go)) }
        let budgets = (console["budgets"]?.array ?? []).compactMap { budget -> AgentPanel.Item? in
            guard let budgetID = budget["id"]?.string, let limit = budget["limit"]?.number else { return nil }
            let spent = budget["spent"]?.number ?? 0
            let names = (budget["models"]?.array ?? []).compactMap { $0["name"]?.string }
            let scope = budget["coverage"]?.string == "all" ? String(localized: "All models") : names.joined(separator: ", ")
            return AgentPanel.Item(id: "budget-" + budgetID, title: String(localized: "\(cost(spent)) of \(cost(limit))"),
                                   subtitle: scope.isEmpty ? nil : scope, state: spent >= limit ? .failed : nil)
        }
        if !budgets.isEmpty {
            sections.append(AgentPanel.Section(id: "budgets", title: String(localized: "Budgets"), footer: console["workspace"]?["usageURL"]?.string,
                                               items: budgets))
        }
        return sections
    }

    private static func resets(percent: Double, at time: Double?) -> String {
        let used = String(localized: "\((percent / 100).formatted(.percent.precision(.fractionLength(0)))) used")
        guard let time else { return used }
        let date = Date(timeIntervalSince1970: time / 1000).formatted(date: .abbreviated, time: .shortened)
        return String(localized: "\(used), resets \(date)")
    }

    static func stats(_ stats: RuntimeJSON?, id: String = OpenCodeRuntimePanel.stats.rawValue) -> AgentPanel {
        guard let data = stats?["data"], data != .null else {
            return AgentPanel(id: id, title: String(localized: "Statistics"), message: String(localized: "OpenCode has no statistics yet."))
        }
        let tokens = data["tokens"]
        let overview = [
            stat("sessions", String(localized: "Sessions"), data["sessions"]),
            stat("prompts", String(localized: "Prompts"), data["prompts"]),
            stat("steps", String(localized: "Steps"), data["steps"]),
            stat("tool-calls", String(localized: "Tool calls"), data["tools"]?["totals"]?["calls"]),
            stat("input", String(localized: "Input tokens"), tokens?["input"]),
            stat("output", String(localized: "Output tokens"), tokens?["output"]),
            stat("cache-read", String(localized: "Cache read"), tokens?["cache"]?["read"]),
            AgentPanel.Item(id: "cost", title: String(localized: "Cost"), subtitle: cost(data["cost"]?.number ?? 0)),
            stat("active-days", String(localized: "Active days"), data["activeDays"]),
            stat("streak", String(localized: "Streak"), data["streak"])
        ]
        let models = (data["models"]?.array ?? []).enumerated().compactMap { index, entry -> AgentPanel.Item? in
            guard let name = OpenCodeRuntimeOptions.identifier(of: entry["model"]) else { return nil }
            let variant = OpenCodeRuntimeOptions.variant(of: entry["model"])
            let steps = entry["steps"]?.int ?? 0
            let total = (entry["tokens"]?["input"]?.int ?? 0) + (entry["tokens"]?["output"]?.int ?? 0)
            return AgentPanel.Item(id: "model-\(index)", title: name,
                                   subtitle: String(localized: "\(steps) steps · \(total.formatted()) tokens · \(cost(entry["cost"]?.number ?? 0))"),
                                   badges: [variant].compactMap { $0 })
        }
        var footer: String?
        if let from = data["range"]?["from"]?.number, let to = data["range"]?["to"]?.number {
            let interval = Date(timeIntervalSince1970: from / 1000)..<Date(timeIntervalSince1970: max(from, to) / 1000)
            footer = interval.formatted(.interval.day().month().year())
        }
        var sections = [AgentPanel.Section(id: "overview", footer: footer, items: overview)]
        if !models.isEmpty { sections.append(AgentPanel.Section(id: "models", title: String(localized: "Models"), items: models)) }
        return AgentPanel(id: id, title: String(localized: "Statistics"), sections: sections)
    }

    struct Status: Sendable {
        var version: String
        var address: String
        var isShared: Bool
        var directory: String?
        var providers: RuntimeJSON?
        var servers: RuntimeJSON?
        var plugins: RuntimeJSON?
    }

    static func status(_ status: Status, id: String = OpenCodeRuntimePanel.status.rawValue) -> AgentPanel {
        var server = [
            AgentPanel.Item(id: "version", title: String(localized: "Version"), subtitle: status.version),
            AgentPanel.Item(id: "address", title: String(localized: "Server"), subtitle: status.address,
                            badges: [status.isShared ? String(localized: "background service") : String(localized: "started by Heka")])
        ]
        if let directory = status.directory { server.append(AgentPanel.Item(id: "directory", title: String(localized: "Folder"), subtitle: directory)) }
        var sections = [AgentPanel.Section(id: "server", title: String(localized: "Server"), items: server)]
        let providers = (status.providers?["data"]?.array ?? []).compactMap { provider -> AgentPanel.Item? in
            guard let providerID = provider["id"]?.string else { return nil }
            let activation = provider["activation"]?.string
            return AgentPanel.Item(id: "provider:" + providerID, title: provider["name"]?.string ?? providerID, subtitle: providerID,
                                   badges: [activation].compactMap { $0 },
                                   state: activation == "disabled" ? .disabled : nil)
        }
        if !providers.isEmpty { sections.append(AgentPanel.Section(id: "providers", title: String(localized: "Providers"), items: providers)) }
        let servers = mcps(status.servers).sections.flatMap(\.items).map { item in
            AgentPanel.Item(id: "mcp:" + item.id, title: item.title, subtitle: item.subtitle, detail: item.detail,
                            state: item.state == .on ? .running : item.state == .off ? .disabled : item.state)
        }
        if !servers.isEmpty { sections.append(AgentPanel.Section(id: "mcp", title: String(localized: "MCP Servers"), items: servers)) }
        let plugins = self.plugins(status.plugins).sections.flatMap(\.items).filter { !$0.badges.contains("builtin") || $0.state == .failed }.map { item in
            AgentPanel.Item(id: "plugin:" + item.id, title: item.title, subtitle: item.subtitle, detail: item.detail, badges: item.badges,
                            state: item.state)
        }
        if !plugins.isEmpty { sections.append(AgentPanel.Section(id: "plugins", title: String(localized: "Plugins"), items: plugins)) }
        return AgentPanel(id: id, title: String(localized: "Status"), sections: sections, actions: [reloadAction])
    }

    static let reloadAction = AgentPanel.Action(id: "reload", title: String(localized: "Reload Configuration"), symbol: "arrow.clockwise",
                                                confirmation: String(localized: "OpenCode reloads its configuration, skills, agents and MCP servers for this folder. Pending approvals and questions are cancelled."))

    static func reload(id: String = OpenCodeRuntimePanel.reload.rawValue) -> AgentPanel {
        AgentPanel(id: id, title: String(localized: "Reload Configuration"),
                   message: String(localized: "Reloads opencode.json, skills, agents, commands and MCP servers for this folder. Running sessions continue with the new configuration; pending approvals and questions are cancelled."),
                   actions: [reloadAction])
    }

    static func sideQuestion(question: String?, answer: String?, id: String = OpenCodeRuntimePanel.btw.rawValue) -> AgentPanel {
        let ask = AgentPanel.Action(id: "ask", title: answer == nil ? String(localized: "Ask") : String(localized: "Ask Another"), symbol: "questionmark.bubble",
                                    input: AgentPanel.Input(title: String(localized: "Side Question"),
                                                            placeholder: String(localized: "Answered from the session’s context, without adding to the conversation"),
                                                            isMultiline: true))
        var sections: [AgentPanel.Section] = []
        if let question { sections.append(AgentPanel.Section(id: "question", items: [AgentPanel.Item(id: "question", title: question)])) }
        let message = answer ?? String(localized: "Ask a one-shot question answered from the session’s context. It doesn’t add to the conversation, but its tokens count toward the session.")
        return AgentPanel(id: id, title: String(localized: "Side Question"), message: message, sections: sections, actions: [ask])
    }

    private static func stat(_ id: String, _ title: String, _ value: RuntimeJSON?) -> AgentPanel.Item {
        AgentPanel.Item(id: id, title: title, subtitle: (value?.int ?? 0).formatted())
    }

    static func cost(_ value: Double) -> String {
        if value > 0, value < 0.01 { return "<" + 0.01.formatted(.currency(code: "USD")) }
        return value.formatted(.currency(code: "USD"))
    }
}

struct OpenCodeRuntimePanelCall: Equatable, Sendable {
    let method: String
    let path: String
    var query: [URLQueryItem] = []
    var body: RuntimeJSON?

    static func location(_ directory: String?) -> [URLQueryItem] {
        directory.map { [URLQueryItem(name: "location[directory]", value: $0)] } ?? []
    }

    static func mcp(_ actionID: String, server: String, directory: String?) -> [OpenCodeRuntimePanelCall]? {
        let encoded = server.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? server
        let connect = OpenCodeRuntimePanelCall(method: "POST", path: "/api/experimental/mcp/\(encoded)/connect", query: location(directory))
        let disconnect = OpenCodeRuntimePanelCall(method: "POST", path: "/api/experimental/mcp/\(encoded)/disconnect", query: location(directory))
        return switch actionID {
        case "connect": [connect]
        case "disconnect": [disconnect]
        case "reconnect": [disconnect, connect]
        default: nil
        }
    }

    static func revoke(_ itemID: String, session: RuntimeJSON?, sessionID: String) -> OpenCodeRuntimePanelCall? {
        if itemID.hasPrefix("saved:") {
            return OpenCodeRuntimePanelCall(method: "DELETE", path: "/api/permission/saved/\(itemID.dropFirst(6))")
        }
        guard itemID.hasPrefix("session:") else { return nil }
        let rules = session?["data"]?["permissions"]?.array ?? []
        let key = String(itemID.dropFirst(8))
        guard let rule = rules.first(where: { OpenCodeRuntimePanels.ruleID($0) == key }), OpenCodeRuntimePanels.isRevocable(rule) else { return nil }
        return OpenCodeRuntimePanelCall(method: "PATCH", path: "/api/session/\(sessionID)",
                                        body: ["permissions": .array(rules.filter { OpenCodeRuntimePanels.ruleID($0) != key })])
    }
}

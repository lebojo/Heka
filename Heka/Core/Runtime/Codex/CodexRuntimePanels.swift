import Foundation

enum CodexRuntimePanelKind: String, CaseIterable, Sendable {
    case skills, mcp, model, permissions, review, rename, goal, status, usage, experimental, plugins, apps, hooks
    case debugConfig = "debug-config"

    init?(command: String) {
        self.init(rawValue: command == "approvals" ? Self.permissions.rawValue : command)
    }

    var needsLoadedThread: Bool {
        [.mcp, .rename, .goal, .experimental, .apps].contains(self)
    }

    var summary: String {
        switch self {
        case .skills: String(localized: "Turn skills on or off and use them")
        case .mcp: String(localized: "Manage MCP servers and their tools")
        case .model: String(localized: "Choose the model and reasoning effort")
        case .permissions: String(localized: "Choose what Codex is allowed to do")
        case .review: String(localized: "Review changes and find issues")
        case .rename: String(localized: "Rename the current thread")
        case .goal: String(localized: "Set or view the goal for a long-running task")
        case .status: String(localized: "Show the session configuration and token usage")
        case .usage: String(localized: "Show account usage and limits")
        case .experimental: String(localized: "Turn experimental features on or off")
        case .plugins: String(localized: "View installed plugins")
        case .apps: String(localized: "Turn apps on or off")
        case .hooks: String(localized: "View lifecycle hooks")
        case .debugConfig: String(localized: "Show config layers for debugging")
        }
    }
}

enum CodexRuntimePermissions: String, CaseIterable, Sendable {
    case readOnly, workspace, fullAccess

    init(sandbox: String) {
        self = switch sandbox {
        case "read-only": .readOnly
        case "danger-full-access": .fullAccess
        default: .workspace
        }
    }

    var approvalPolicy: String { self == .fullAccess ? "never" : "on-request" }

    var sandbox: String {
        switch self {
        case .readOnly: "read-only"
        case .workspace: "workspace-write"
        case .fullAccess: "danger-full-access"
        }
    }

    var sandboxPolicy: RuntimeJSON {
        switch self {
        case .readOnly: ["type": "readOnly", "networkAccess": false]
        case .workspace: ["type": "workspaceWrite", "writableRoots": [], "networkAccess": false, "excludeTmpdirEnvVar": false, "excludeSlashTmp": false]
        case .fullAccess: ["type": "dangerFullAccess"]
        }
    }

    var title: String {
        switch self {
        case .readOnly: String(localized: "Read Only")
        case .workspace: String(localized: "Default")
        case .fullAccess: String(localized: "Full Access")
        }
    }

    var systemImage: String {
        switch self {
        case .readOnly: "eye"
        case .workspace: "square.and.pencil"
        case .fullAccess: "exclamationmark.shield"
        }
    }

    var summary: String {
        switch self {
        case .readOnly: String(localized: "Codex can read files and asks before editing or running commands.")
        case .workspace: String(localized: "Codex can edit files and run commands in the workspace, and asks before anything else.")
        case .fullAccess: String(localized: "Codex can edit any file and run any command without asking.")
        }
    }
}

struct CodexRuntimeStatus: Equatable, Sendable {
    var threadID: String
    var directory: String?
    var model: String?
    var effort: String?
    var permissions: CodexRuntimePermissions
    var tokenUsage: RuntimeJSON?
    var planType: String?
    var rateLimits: RuntimeJSON?
}

enum CodexRuntimePanels {
    enum ActionID {
        static let toggle = "toggle"
        static let use = "use"
        static let reload = "reload"
        static let select = "select"
        static let login = "login"
        static let start = "start"
        static let rename = "rename"
        static let set = "set"
        static let pause = "pause"
        static let resume = "resume"
        static let clear = "clear"
    }

    static let compactCommand = "compact"
    private static let toolPreviewLimit = 60

    static func commands(skills: [CodexRuntimeSkill]) -> [NativeAgentCommand] {
        let builtIns = CodexRuntimePanelKind.allCases.map { NativeAgentCommand(name: $0.rawValue, summary: $0.summary, opensPanel: true) }
            + [NativeAgentCommand(name: compactCommand, summary: String(localized: "Summarize the conversation to free up context"))]
        let names = Set(builtIns.map(\.name))
        return builtIns + skills.filter { !names.contains($0.name) }.map { NativeAgentCommand(name: $0.name, summary: $0.summary) }
    }

    static func skills(_ list: RuntimeJSON) -> AgentPanel {
        var paths = Set<String>()
        let entries = list["data"]?.array ?? []
        let skills = entries.flatMap { $0["skills"]?.array ?? [] }.filter { skill in
            guard let path = skill["path"]?.string else { return false }
            return paths.insert(path).inserted
        }
        let scopes = ["repo", "user", "system", "admin"]
        var sections = scopes.compactMap { scope -> AgentPanel.Section? in
            let items = skills.filter { $0["scope"]?.string == scope }.compactMap(skillItem)
            return items.isEmpty ? nil : AgentPanel.Section(id: scope, title: scopeTitle(scope), items: items)
        }
        let others = skills.filter { !scopes.contains($0["scope"]?.string ?? "") }.compactMap(skillItem)
        if !others.isEmpty { sections.append(AgentPanel.Section(id: "other", title: String(localized: "Other"), items: others)) }
        let errors = entries.flatMap { $0["errors"]?.array ?? [] }.enumerated().map { index, error in
            AgentPanel.Item(id: "error-\(index)", title: error["path"]?.string ?? "", subtitle: error["message"]?.string, state: .failed)
        }
        if !errors.isEmpty { sections.append(AgentPanel.Section(id: "errors", title: String(localized: "Errors"), items: errors)) }
        return AgentPanel(id: CodexRuntimePanelKind.skills.rawValue, title: String(localized: "Skills"),
                          message: skills.isEmpty ? String(localized: "No skills found.") : nil, isSearchable: true,
                          sections: sections, actions: [reloadAction])
    }

    static func mcp(_ servers: [RuntimeJSON], configured: RuntimeJSON?) -> AgentPanel {
        let configuredNames = configured?.object ?? [:]
        let listed = Set(servers.compactMap { $0["name"]?.string })
        let missing = configuredNames.keys.sorted().filter { !listed.contains($0) }.map { name -> RuntimeJSON in
            ["name": .string(name), "runtimeStatus": configuredNames[name]?["enabled"]?.bool == false ? "disabled" : "notStarted"]
        }
        let items = (servers + missing).compactMap { mcpItem($0, configuration: $0["name"]?.string.flatMap { configuredNames[$0] }) }
        return AgentPanel(id: CodexRuntimePanelKind.mcp.rawValue, title: String(localized: "MCP Servers"),
                          message: items.isEmpty ? String(localized: "No MCP servers are configured.") : nil, isSearchable: items.count > 8,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "servers", items: items)], actions: [reloadAction])
    }

    static func model(_ options: NativeAgentOptions) -> AgentPanel {
        let current = options.currentModel?.id
        let models = options.choices.map { model in
            AgentPanel.Item(id: "model:" + model.id, title: model.name, subtitle: model.name == model.id ? nil : model.id,
                            badges: model.isDefault ? [String(localized: "default")] : [],
                            state: model.id == current ? .selected : .unselected, primaryAction: ActionID.select)
        }
        let efforts = options.efforts.map { effort in
            AgentPanel.Item(id: "effort:" + effort, title: effort.capitalized,
                            badges: effort == options.currentModel?.defaultEffort ? [String(localized: "default")] : [],
                            state: effort == options.shownEffort ? .selected : .unselected, primaryAction: ActionID.select)
        }
        var sections = [AgentPanel.Section(id: "models", title: String(localized: "Model"), items: models)]
        if !efforts.isEmpty { sections.append(AgentPanel.Section(id: "efforts", title: String(localized: "Reasoning Effort"), items: efforts)) }
        return AgentPanel(id: CodexRuntimePanelKind.model.rawValue, title: String(localized: "Model"),
                          message: models.isEmpty ? String(localized: "Codex has not listed its models yet.") : nil, sections: models.isEmpty ? [] : sections)
    }

    static func permissions(_ current: CodexRuntimePermissions) -> AgentPanel {
        let items = CodexRuntimePermissions.allCases.map { preset in
            let isLocked = preset == .fullAccess && current != .fullAccess
            return AgentPanel.Item(id: preset.rawValue, title: preset.title, subtitle: preset.summary,
                                   state: preset == current ? .selected : isLocked ? .disabled : .unselected,
                                   primaryAction: isLocked ? nil : ActionID.select)
        }
        let footer = String(localized: "Full access can only be chosen when the session starts. Changes apply from the next message.")
        return AgentPanel(id: CodexRuntimePanelKind.permissions.rawValue, title: String(localized: "Permissions"),
                          sections: [AgentPanel.Section(id: "presets", footer: footer, items: items)])
    }

    static func review() -> AgentPanel {
        let items = [
            AgentPanel.Item(id: "uncommittedChanges", title: String(localized: "Uncommitted Changes"),
                            subtitle: String(localized: "Review staged, unstaged and untracked changes"), primaryAction: ActionID.start,
                            actions: [AgentPanel.Action(id: ActionID.start, title: String(localized: "Start Review"), symbol: "play")]),
            reviewItem("baseBranch", title: String(localized: "Against a Base Branch"), subtitle: String(localized: "Review the changes since a branch"),
                       input: AgentPanel.Input(title: String(localized: "Base Branch"), placeholder: "main", initial: "main")),
            reviewItem("commit", title: String(localized: "A Commit"), subtitle: String(localized: "Review the changes of one commit"),
                       input: AgentPanel.Input(title: String(localized: "Commit"), placeholder: String(localized: "Commit SHA"))),
            reviewItem("custom", title: String(localized: "Custom Instructions"), subtitle: String(localized: "Describe what to review"),
                       input: AgentPanel.Input(title: String(localized: "Review Instructions"), isMultiline: true)),
        ]
        return AgentPanel(id: CodexRuntimePanelKind.review.rawValue, title: String(localized: "Review"),
                          sections: [AgentPanel.Section(id: "targets", items: items)])
    }

    static func rename(_ thread: RuntimeJSON?, suggestion: String) -> AgentPanel {
        let name = thread?["name"]?.string
        let action = AgentPanel.Action(id: ActionID.rename, title: String(localized: "Rename"), symbol: "pencil",
                                       input: AgentPanel.Input(title: String(localized: "Thread Name"), initial: suggestion.isEmpty ? name ?? "" : suggestion))
        let item = AgentPanel.Item(id: "name", title: name ?? String(localized: "Untitled"), subtitle: thread?["preview"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                                   primaryAction: ActionID.rename, actions: [action])
        return AgentPanel(id: CodexRuntimePanelKind.rename.rawValue, title: String(localized: "Rename Thread"),
                          sections: [AgentPanel.Section(id: "thread", items: [item])], actions: [action])
    }

    static func goal(_ goal: RuntimeJSON?) -> AgentPanel {
        let objective = goal?["objective"]?.string
        let set = AgentPanel.Action(id: ActionID.set, title: objective == nil ? String(localized: "Set Goal") : String(localized: "Change Goal"), symbol: "target",
                                    input: AgentPanel.Input(title: String(localized: "Goal"), initial: objective ?? "", isMultiline: true))
        guard let goal, let objective else {
            return AgentPanel(id: CodexRuntimePanelKind.goal.rawValue, title: String(localized: "Goal"),
                              message: String(localized: "No goal is set. With a goal, Codex keeps working on a long-running task until it is done."), actions: [set])
        }
        let status = goal["status"]?.string ?? "active"
        let isPaused = status == "paused"
        let toggle = isPaused
            ? AgentPanel.Action(id: ActionID.resume, title: String(localized: "Resume"), symbol: "play")
            : AgentPanel.Action(id: ActionID.pause, title: String(localized: "Pause"), symbol: "pause")
        let clear = AgentPanel.Action(id: ActionID.clear, title: String(localized: "Clear Goal"), symbol: "trash", role: .destructive,
                                      confirmation: String(localized: "Clear the goal of this thread?"))
        var usage = [goalStatusTitle(status)]
        if let used = goal["tokensUsed"]?.int {
            usage.append(goal["tokenBudget"]?.int.map { String(localized: "\(used.formatted()) of \($0.formatted()) tokens") } ?? String(localized: "\(used.formatted()) tokens"))
        }
        let actions = status == "complete" ? [clear] : [toggle, clear]
        let item = AgentPanel.Item(id: "goal", title: objective, subtitle: usage.joined(separator: " · "), detail: objective,
                                   state: isPaused ? .disabled : status == "active" ? .running : nil, actions: actions)
        return AgentPanel(id: CodexRuntimePanelKind.goal.rawValue, title: String(localized: "Goal"),
                          sections: [AgentPanel.Section(id: "goal", items: [item])], actions: [set])
    }

    static func status(_ status: CodexRuntimeStatus) -> AgentPanel {
        var session = [field("thread", String(localized: "Thread"), status.threadID)]
        if let directory = status.directory { session.append(field("directory", String(localized: "Directory"), directory)) }
        if let model = status.model { session.append(field("model", String(localized: "Model"), model)) }
        if let effort = status.effort { session.append(field("effort", String(localized: "Reasoning Effort"), effort.capitalized)) }
        session.append(field("permissions", String(localized: "Permissions"), status.permissions.title))
        if let plan = status.planType { session.append(field("plan", String(localized: "Plan"), plan.capitalized)) }
        var sections = [AgentPanel.Section(id: "session", title: String(localized: "Session"), items: session)]
        if let context = contextItems(status.tokenUsage) { sections.append(context) }
        sections += limitSections(status.rateLimits)
        return AgentPanel(id: CodexRuntimePanelKind.status.rawValue, title: String(localized: "Status"), sections: sections, actions: [refreshAction])
    }

    static func usage(rateLimits: RuntimeJSON?, usage: RuntimeJSON?) -> AgentPanel {
        var sections = limitSections(rateLimits)
        if let credits = rateLimits?["rateLimitResetCredits"]?["availableCount"]?.int, credits > 0 {
            sections.append(AgentPanel.Section(id: "resets", items: [field("resets", String(localized: "Limit Resets Available"), credits.formatted())]))
        }
        let summary = usage?["summary"]
        let activity = [
            summary?["lifetimeTokens"]?.int.map { field("lifetime", String(localized: "Lifetime Tokens"), $0.formatted()) },
            summary?["peakDailyTokens"]?.int.map { field("peak", String(localized: "Peak Daily Tokens"), $0.formatted()) },
            summary?["currentStreakDays"]?.int.map { field("streak", String(localized: "Current Streak"), String(localized: "\($0) days")) },
            summary?["longestStreakDays"]?.int.map { field("longestStreak", String(localized: "Longest Streak"), String(localized: "\($0) days")) },
        ].compactMap(\.self)
        if !activity.isEmpty { sections.append(AgentPanel.Section(id: "activity", title: String(localized: "Activity"), items: activity)) }
        return AgentPanel(id: CodexRuntimePanelKind.usage.rawValue, title: String(localized: "Usage"),
                          message: sections.isEmpty ? String(localized: "Codex did not report any usage.") : nil, sections: sections, actions: [refreshAction])
    }

    static func experimental(_ features: [RuntimeJSON]) -> AgentPanel {
        let items = features.filter { $0["stage"]?.string == "beta" }.compactMap { feature -> AgentPanel.Item? in
            guard let name = feature["name"]?.string else { return nil }
            return AgentPanel.Item(id: name, title: feature["displayName"]?.string ?? name, subtitle: feature["description"]?.string,
                                   detail: feature["announcement"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                                   state: feature["enabled"]?.bool == true ? .on : .off, primaryAction: ActionID.toggle)
        }
        return AgentPanel(id: CodexRuntimePanelKind.experimental.rawValue, title: String(localized: "Experimental Features"),
                          message: items.isEmpty ? String(localized: "No experimental features are available.") : nil,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "features", footer: String(localized: "Changes are saved to your Codex configuration."), items: items)])
    }

    static func plugins(_ installed: RuntimeJSON) -> AgentPanel {
        let sections = (installed["marketplaces"]?.array ?? []).compactMap { marketplace -> AgentPanel.Section? in
            let items = (marketplace["plugins"]?.array ?? []).filter { $0["installed"]?.bool == true }.compactMap { plugin -> AgentPanel.Item? in
                guard let id = plugin["id"]?.string else { return nil }
                let interface = plugin["interface"]
                return AgentPanel.Item(id: id, title: interface?["displayName"]?.string ?? plugin["name"]?.string ?? id,
                                       subtitle: interface?["shortDescription"]?.string, detail: interface?["longDescription"]?.string,
                                       badges: [plugin["version"]?.string ?? plugin["localVersion"]?.string].compactMap(\.self),
                                       state: plugin["enabled"]?.bool == false ? .disabled : nil)
            }
            guard !items.isEmpty, let name = marketplace["name"]?.string else { return nil }
            return AgentPanel.Section(id: name, title: marketplace["interface"]?["displayName"]?.string ?? name, items: items)
        }
        return AgentPanel(id: CodexRuntimePanelKind.plugins.rawValue, title: String(localized: "Plugins"),
                          message: sections.isEmpty ? String(localized: "No plugins are installed.") : nil, isSearchable: true, sections: sections)
    }

    static func apps(_ apps: [RuntimeJSON]) -> AgentPanel {
        let items = apps.filter { $0["isAccessible"]?.bool == true }.compactMap { app -> AgentPanel.Item? in
            guard let id = app["id"]?.string else { return nil }
            return AgentPanel.Item(id: id, title: app["name"]?.string ?? id, subtitle: app["description"]?.string,
                                   badges: app["pluginDisplayNames"]?.array?.compactMap(\.string) ?? [],
                                   state: app["isEnabled"]?.bool == false ? .off : .on, primaryAction: ActionID.toggle)
        }
        return AgentPanel(id: CodexRuntimePanelKind.apps.rawValue, title: String(localized: "Apps"),
                          message: items.isEmpty ? String(localized: "No apps are connected.") : nil, isSearchable: true,
                          sections: items.isEmpty ? [] : [AgentPanel.Section(id: "apps", items: items)])
    }

    static func hooks(_ list: RuntimeJSON) -> AgentPanel {
        let entries = list["data"]?.array ?? []
        var keys = Set<String>()
        let hooks = entries.flatMap { $0["hooks"]?.array ?? [] }.filter { hook in
            guard let key = hook["key"]?.string else { return false }
            return keys.insert(key).inserted
        }
        var events: [String] = []
        hooks.compactMap { $0["eventName"]?.string }.forEach { if !events.contains($0) { events.append($0) } }
        var sections = events.map { event in
            AgentPanel.Section(id: event, title: event, items: hooks.filter { $0["eventName"]?.string == event }.compactMap(hookItem))
        }
        let problems = entries.flatMap { ($0["warnings"]?.array ?? []).compactMap(\.string) + ($0["errors"]?.array ?? []).compactMap { $0["message"]?.string } }
        if !problems.isEmpty {
            sections.append(AgentPanel.Section(id: "problems", title: String(localized: "Problems"), items: problems.enumerated().map { index, text in
                AgentPanel.Item(id: "problem-\(index)", title: text, state: .failed)
            }))
        }
        return AgentPanel(id: CodexRuntimePanelKind.hooks.rawValue, title: String(localized: "Hooks"),
                          message: hooks.isEmpty ? String(localized: "No hooks are installed.") : nil, sections: sections, actions: [refreshAction])
    }

    static func debugConfig(_ config: RuntimeJSON) -> AgentPanel {
        let layers = (config["layers"]?.array ?? []).map { layer in
            var line = "- " + layerName(layer["name"] ?? .null)
            if let reason = layer["disabledReason"]?.string { line += " (" + String(localized: "disabled: \(reason)") + ")" }
            return line
        }
        let text = ([String(localized: "Config layers, highest precedence first:")] + (layers.isEmpty ? ["- " + String(localized: "none")] : layers))
            .joined(separator: "\n")
        return AgentPanel(id: CodexRuntimePanelKind.debugConfig.rawValue, title: String(localized: "Config Layers"), message: text, isMonospaced: true,
                          actions: [refreshAction])
    }

    static let reloadAction = AgentPanel.Action(id: ActionID.reload, title: String(localized: "Reload"), symbol: "arrow.clockwise")
    static let refreshAction = AgentPanel.Action(id: ActionID.reload, title: String(localized: "Refresh"), symbol: "arrow.clockwise")

    private static func skillItem(_ skill: RuntimeJSON) -> AgentPanel.Item? {
        guard let name = skill["name"]?.string, let path = skill["path"]?.string else { return nil }
        let enabled = skill["enabled"]?.bool != false
        let description = skill["description"]?.string ?? ""
        let summary = skill["interface"]?["shortDescription"]?.string ?? skill["shortDescription"]?.string ?? description
        let plugin = skill["pluginId"]?.string.map { _ in String(localized: "plugin") }
        let use = AgentPanel.Action(id: ActionID.use, title: String(localized: "Use Skill"), symbol: "paperplane")
        return AgentPanel.Item(id: path, title: name, subtitle: summary.isEmpty ? nil : summary,
                               detail: [description, path].filter { !$0.isEmpty }.joined(separator: "\n\n"),
                               badges: plugin.map { [$0] } ?? [], state: enabled ? .on : .off, primaryAction: ActionID.toggle,
                               actions: enabled ? [use] : [])
    }

    private static func scopeTitle(_ scope: String) -> String {
        switch scope {
        case "repo": String(localized: "Project")
        case "user": String(localized: "User")
        case "system": String(localized: "System")
        default: String(localized: "Admin")
        }
    }

    private static func mcpItem(_ server: RuntimeJSON, configuration: RuntimeJSON?) -> AgentPanel.Item? {
        guard let name = server["name"]?.string else { return nil }
        let status = server["runtimeStatus"]?.string
        let tools = (server["tools"]?.object ?? [:]).keys.sorted()
        var subtitle = [status.map(mcpStatusTitle)].compactMap(\.self)
        if !tools.isEmpty { subtitle.append(tools.count == 1 ? String(localized: "1 tool") : String(localized: "\(tools.count) tools")) }
        var detail = tools.prefix(toolPreviewLimit).joined(separator: ", ")
        if tools.count > toolPreviewLimit { detail += " " + String(localized: "and \(tools.count - toolPreviewLimit) more") }
        if let error = server["toolsError"]?.string { detail = [detail, error].filter { !$0.isEmpty }.joined(separator: "\n\n") }
        let auth = server["authStatus"]?.string
        var badges = [server["pluginId"]?.string.map { String($0.prefix { $0 != "@" }) }].compactMap(\.self)
        if auth == "oAuth" { badges.append(String(localized: "signed in")) }
        let needsLogin = auth == "notLoggedIn" || status == "authenticationRequired"
        let actions = needsLogin ? [AgentPanel.Action(id: ActionID.login, title: String(localized: "Sign In"), symbol: "person.badge.key")] : []
        let state: AgentPanel.Item.State? = if let configuration {
            configuration["enabled"]?.bool == false ? .off : .on
        } else {
            switch status {
            case "connected": .running
            case "failed", "authenticationRequired": .failed
            case "disabled": .disabled
            default: nil
            }
        }
        return AgentPanel.Item(id: name, title: name, subtitle: subtitle.isEmpty ? nil : subtitle.joined(separator: " · "),
                               detail: detail.isEmpty ? nil : detail, badges: badges, state: state,
                               primaryAction: configuration == nil ? nil : ActionID.toggle, actions: actions)
    }

    private static func mcpStatusTitle(_ status: String) -> String {
        switch status {
        case "notStarted": String(localized: "Not started")
        case "starting": String(localized: "Starting")
        case "connected": String(localized: "Connected")
        case "authenticationRequired": String(localized: "Sign-in required")
        case "failed": String(localized: "Failed")
        case "cancelled": String(localized: "Cancelled")
        case "disabled": String(localized: "Disabled")
        default: status
        }
    }

    private static func reviewItem(_ id: String, title: String, subtitle: String, input: AgentPanel.Input) -> AgentPanel.Item {
        AgentPanel.Item(id: id, title: title, subtitle: subtitle, primaryAction: ActionID.start,
                        actions: [AgentPanel.Action(id: ActionID.start, title: String(localized: "Start Review"), symbol: "play", input: input)])
    }

    private static func goalStatusTitle(_ status: String) -> String {
        switch status {
        case "active": String(localized: "Active")
        case "paused": String(localized: "Paused")
        case "blocked": String(localized: "Blocked")
        case "usageLimited": String(localized: "Usage limit reached")
        case "budgetLimited": String(localized: "Token budget reached")
        case "complete": String(localized: "Complete")
        default: status
        }
    }

    private static func field(_ id: String, _ title: String, _ value: String) -> AgentPanel.Item {
        AgentPanel.Item(id: id, title: title, subtitle: value)
    }

    private static func contextItems(_ usage: RuntimeJSON?) -> AgentPanel.Section? {
        guard let usage, let total = usage["total"]?["totalTokens"]?.int else { return nil }
        var items = [field("total", String(localized: "Tokens Used"), total.formatted())]
        if let window = usage["modelContextWindow"]?.int, window > 0, let last = usage["last"]?["totalTokens"]?.int {
            let left = (Double(min(100, max(0, 100 - last * 100 / window))) / 100).formatted(.percent)
            items.append(field("window", String(localized: "Context Window"),
                               String(localized: "\(left) left (\(last.formatted()) of \(window.formatted()) tokens)")))
        }
        return AgentPanel.Section(id: "context", title: String(localized: "Context"), items: items)
    }

    private static func limitSections(_ response: RuntimeJSON?) -> [AgentPanel.Section] {
        guard let response else { return [] }
        let snapshots = response["rateLimitsByLimitId"]?.object.map { byID in byID.keys.sorted().compactMap { byID[$0] } } ?? [response["rateLimits"]].compactMap(\.self)
        return snapshots.compactMap { snapshot -> AgentPanel.Section? in
            let id = snapshot["limitId"]?.string ?? "limits"
            var items = [("primary", snapshot["primary"]), ("secondary", snapshot["secondary"])].compactMap { key, window -> AgentPanel.Item? in
                guard let window, let used = window["usedPercent"]?.number else { return nil }
                var value = String(localized: "\((used.rounded() / 100).formatted(.percent)) used")
                if let reset = window["resetsAt"]?.number {
                    value += " · " + String(localized: "resets \(Date(timeIntervalSince1970: reset).formatted(date: .abbreviated, time: .shortened))")
                }
                return field(id + "-" + key, windowTitle(window["windowDurationMins"]?.int), value)
            }
            if let credits = snapshot["credits"], credits["hasCredits"]?.bool == true {
                let balance = credits["unlimited"]?.bool == true ? String(localized: "Unlimited") : credits["balance"]?.string ?? "0"
                items.append(field(id + "-credits", String(localized: "Credits"), balance))
            }
            guard !items.isEmpty else { return nil }
            let title = snapshot["limitName"]?.string ?? (snapshots.count > 1 ? id : String(localized: "Limits"))
            return AgentPanel.Section(id: "limits-" + id, title: title, items: items)
        }
    }

    private static func windowTitle(_ minutes: Int?) -> String {
        guard let minutes else { return String(localized: "Limit") }
        if minutes % 10080 == 0 { return minutes == 10080 ? String(localized: "Weekly Limit") : String(localized: "\(minutes / 10080)-Week Limit") }
        if minutes % 1440 == 0 { return minutes == 1440 ? String(localized: "Daily Limit") : String(localized: "\(minutes / 1440)-Day Limit") }
        if minutes % 60 == 0 { return String(localized: "\(minutes / 60)-Hour Limit") }
        return String(localized: "\(minutes)-Minute Limit")
    }

    private static func hookItem(_ hook: RuntimeJSON) -> AgentPanel.Item? {
        guard let key = hook["key"]?.string else { return nil }
        let handler = switch hook["handlerType"]?.string {
        case "command": hook["command"]?.string ?? ""
        case "mcpTool": [hook["server"]?.string, hook["tool"]?.string].compactMap(\.self).joined(separator: " / ")
        default: hook["handlerType"]?.string ?? ""
        }
        let matcher = hook["matcher"]?.string.flatMap { $0.isEmpty ? nil : $0 }
        let badges = [hook["source"]?.string, hook["trustStatus"]?.string].compactMap(\.self)
        return AgentPanel.Item(id: key, title: handler, subtitle: matcher.map { String(localized: "Matches \($0)") },
                               detail: hook["sourcePath"]?.string, badges: badges, state: hook["enabled"]?.bool == false ? .disabled : nil)
    }

    private static func layerName(_ name: RuntimeJSON) -> String {
        let type = name["type"]?.string ?? "unknown"
        let location = name["file"]?.string ?? name["dotCodexFolder"]?.string ?? name["domain"]?.string ?? name["name"]?.string
        var text = location.map { "\(type): \($0)" } ?? type
        if let profile = name["profile"]?.string { text += " [profile \(profile)]" }
        return text
    }
}

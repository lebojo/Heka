import Foundation

enum ClaudeRuntimeReports {
    typealias Item = AgentPanel.Item
    typealias Section = AgentPanel.Section

    struct Status: Equatable, Sendable {
        var version: String?
        var sessionID: String?
        var directory: String
        var permissionMode: String?
        var outputStyle: String?
    }

    static func context(_ usage: RuntimeJSON?) -> AgentPanel {
        let maximum = max(usage?["maxTokens"]?.int ?? 0, 1)
        let share = { (tokens: Int) in (Double(tokens) / Double(maximum)).formatted(.percent.precision(.fractionLength(0...1))) }
        let row = { (id: String, title: String, tokens: Int, badges: [String]) in
            Item(id: id, title: title, subtitle: "\(ClaudeRuntimePanels.tokenCount(tokens)) · \(share(tokens))", badges: badges)
        }
        let categories = (usage?["categories"]?.array ?? []).compactMap { category -> Item? in
            guard let name = category["name"]?.string else { return nil }
            let deferred = category["kind"]?.string == "deferred" || category["isDeferred"]?.bool == true
            return row(category["id"]?.string ?? name, name, category["tokens"]?.int ?? 0, deferred ? [String(localized: "Deferred")] : [])
        }
        let threshold = usage?["autoCompactThreshold"]?.int
        let compaction = usage?["isAutoCompactEnabled"]?.bool == true
            ? threshold.map { String(localized: "Auto-compact starts at \(ClaudeRuntimePanels.tokenCount($0)).") }
            : String(localized: "Auto-compact is off.")
        let memory = (usage?["memoryFiles"]?.array ?? []).compactMap { file -> Item? in
            guard let path = file["path"]?.string else { return nil }
            return row(path, ClaudeRuntimePanels.abbreviated(path), file["tokens"]?.int ?? 0, file["type"]?.string.map { [$0] } ?? [])
        }
        let skills = sortedByTokens(usage?["skills"]?["skillFrontmatter"]?.array).compactMap { skill -> Item? in
            guard let name = skill["name"]?.string else { return nil }
            return row(name, name, skill["tokens"]?.int ?? 0, [ClaudeRuntimePanels.sourceLabel(skill["source"]?.string ?? "", plugin: skill["pluginName"]?.string)])
        }
        let agents = sortedByTokens(usage?["agents"]?.array).compactMap { agent -> Item? in
            guard let name = agent["agentType"]?.string else { return nil }
            return row(name, name, agent["tokens"]?.int ?? 0, [ClaudeRuntimePanels.sourceLabel(agent["source"]?.string ?? "", plugin: nil)])
        }
        let tools = sortedByTokens(usage?["mcpTools"]?.array).compactMap { tool -> Item? in
            guard let name = tool["name"]?.string else { return nil }
            var badges = tool["serverName"]?.string.map { [$0] } ?? []
            if tool["isLoaded"]?.bool == false { badges.append(String(localized: "Deferred")) }
            return row(name, name, tool["tokens"]?.int ?? 0, badges)
        }
        let sections = [
            Section(id: "categories", title: String(localized: "Usage by Category"), footer: compaction, items: categories),
            Section(id: "memory", title: String(localized: "Memory Files"), items: memory),
            Section(id: "skills", title: String(localized: "Skills"), items: skills),
            Section(id: "agents", title: String(localized: "Custom Agents"), items: agents),
            Section(id: "mcp", title: String(localized: "MCP Tools"), items: tools),
        ].filter { !$0.items.isEmpty }
        let total = usage?["totalTokens"]?.int ?? 0
        let model = usage?["model"]?.string.map { "\($0) · " } ?? ""
        return AgentPanel(id: ClaudeRuntimePanelKind.context.rawValue, title: String(localized: "Context Usage"),
                          message: "\(model)\(String(localized: "\(ClaudeRuntimePanels.tokenCount(total)) of \(ClaudeRuntimePanels.tokenCount(maximum)) used (\(share(total)))"))",
                          isSearchable: true, sections: sections)
    }

    static func usage(_ usage: RuntimeJSON?) -> AgentPanel {
        let session = usage?["session"]
        var items = [
            Item(id: "cost", title: String(localized: "Cost"), subtitle: (session?["total_cost_usd"]?.number ?? 0).formatted(.currency(code: "USD"))),
            Item(id: "api-duration", title: String(localized: "API duration"), subtitle: duration(session?["total_api_duration_ms"]?.number)),
            Item(id: "duration", title: String(localized: "Wall duration"), subtitle: duration(session?["total_duration_ms"]?.number)),
            Item(id: "changes", title: String(localized: "Code changes"),
                 subtitle: String(localized: "\(session?["total_lines_added"]?.int ?? 0) lines added, \(session?["total_lines_removed"]?.int ?? 0) removed")),
        ]
        for (model, usage) in (session?["model_usage"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            let tokens = String(localized: "\(usage["inputTokens"]?.int ?? 0) in, \(usage["outputTokens"]?.int ?? 0) out, \(usage["cacheReadInputTokens"]?.int ?? 0) cache read, \(usage["cacheCreationInputTokens"]?.int ?? 0) cache write")
            items.append(Item(id: "model:\(model)", title: model, subtitle: "\((usage["costUSD"]?.number ?? 0).formatted(.currency(code: "USD"))) · \(tokens)"))
        }
        var sections = [Section(id: "session", title: String(localized: "This Session"), items: items)]
        if usage?["rate_limits_available"]?.bool == true, let limits = usage?["rate_limits"] {
            let windows: [(String, String)] = [
                ("five_hour", String(localized: "Current session")),
                ("seven_day", String(localized: "Current week (all models)")),
                ("seven_day_opus", String(localized: "Current week (Opus)")),
                ("seven_day_sonnet", String(localized: "Current week (Sonnet)")),
            ]
            var rows = windows.compactMap { key, title in limit(limits[key], id: key, title: title) }
            rows += (limits["model_scoped"]?.array ?? []).enumerated().compactMap { index, window in
                let title = window["label"]?.string ?? window["name"]?.string ?? window["model"]?.string
                return title.flatMap { limit(window, id: "model_scoped:\(index)", title: String(localized: "Current week (\($0))")) }
            }
            if !rows.isEmpty { sections.append(Section(id: "limits", title: String(localized: "Plan Limits"), items: rows)) }
        }
        return AgentPanel(id: ClaudeRuntimePanelKind.usage.rawValue, title: String(localized: "Usage"), sections: sections)
    }

    static func permissions(_ response: RuntimeJSON?) -> AgentPanel {
        let state = response?["state"]
        let rules = state?["rules"]?.array ?? []
        let behaviors = [("allow", String(localized: "Allow")), ("ask", String(localized: "Ask")), ("deny", String(localized: "Deny"))]
        var sections = behaviors.compactMap { behavior, title -> Section? in
            let items = rules.filter { $0["behavior"]?.string == behavior }.compactMap { rule -> Item? in
                guard let text = rule["rule"]?.string else { return nil }
                let source = rule["source"]?.string ?? ""
                var badges = [ClaudeRuntimePanels.sourceLabel(source, plugin: nil)]
                if rule["notInEffect"]?.bool == true { badges.append(String(localized: "Not in effect")) }
                let description = rule["description"].map { [$0["prefix"]?.string, $0["emphasis"]?.string, $0["suffix"]?.string].compactMap(\.self).joined() }
                return Item(id: "\(behavior):\(source):\(text)", title: text, subtitle: description?.isEmpty == false ? description : nil, badges: badges)
            }
            return items.isEmpty ? nil : Section(id: behavior, title: title, items: items)
        }
        var directories: [Item] = []
        if let cwd = state?["originalCwd"]?.string {
            directories.append(Item(id: cwd, title: ClaudeRuntimePanels.abbreviated(cwd), badges: [String(localized: "Working directory")]))
        }
        for directory in state?["workspaceDirectories"]?.array ?? [] {
            guard let path = directory["path"]?.string, !directories.contains(where: { $0.id == path }) else { continue }
            directories.append(Item(id: path, title: ClaudeRuntimePanels.abbreviated(path),
                                    badges: [ClaudeRuntimePanels.sourceLabel(directory["source"]?.string ?? "", plugin: nil)]))
        }
        if !directories.isEmpty { sections.append(Section(id: "directories", title: String(localized: "Workspace Directories"), items: directories)) }
        let message: String? = if state?["withheld"]?.bool == true {
            String(localized: "Claude Code withheld the details of these rules.")
        } else if rules.isEmpty {
            String(localized: "No permission rules. Heka asks you before Claude uses a tool that needs approval.")
        } else {
            nil
        }
        return AgentPanel(id: ClaudeRuntimePanelKind.permissions.rawValue, title: String(localized: "Permissions"), message: message,
                          isSearchable: rules.count > 8, sections: sections)
    }

    static func hooks(_ listing: RuntimeJSON?) -> AgentPanel {
        let hooks = listing?["hooks"]?.array ?? []
        let sections = (listing?["events"]?.array ?? []).compactMap { event -> Section? in
            guard let name = event["name"]?.string else { return nil }
            let items = hooks.enumerated().filter { $0.element["event"]?.string == name }.map { index, hook in
                let matcher = hook["matcher"]?.string ?? ""
                let source = hook["sourceLabel"]?.string ?? hook["source"]?.string ?? ""
                let subtitle = matcher.isEmpty ? source : String(localized: "Matcher: \(matcher) · \(source)")
                var detail = "\(hook["contentLabel"]?.string ?? String(localized: "Command")): \(hook["commandText"]?.string ?? "")"
                if let timeout = hook["timeout"]?.int { detail += "\n" + String(localized: "Timeout: \(timeout) s") }
                return Item(id: "\(name)#\(index)", title: hook["displayText"]?.string ?? "", subtitle: subtitle, detail: detail,
                            badges: [hook["type"]?.string, hook["pluginName"]?.string].compactMap(\.self),
                            state: hook["disabled"]?.bool == true ? .disabled : nil)
            }
            return items.isEmpty ? nil : Section(id: name, title: name, footer: event["summary"]?.string, items: items)
        }
        let message: String? = if listing?["policy"]?["allDisabled"]?.bool == true {
            String(localized: "All hooks are turned off.")
        } else if sections.isEmpty {
            String(localized: "No hooks are configured.")
        } else {
            nil
        }
        return AgentPanel(id: ClaudeRuntimePanelKind.hooks.rawValue, title: String(localized: "Hooks"), message: message,
                          isSearchable: hooks.count > 8, sections: sections)
    }

    static func status(_ status: Status, settings: RuntimeJSON?, servers: RuntimeJSON?) -> AgentPanel {
        let applied = settings?["applied"]
        let list = servers?["mcpServers"]?.array ?? []
        let counts = Dictionary(grouping: list) { $0["status"]?.string ?? "" }.mapValues(\.count)
        let mcp = ["connected", "pending", "needs-auth", "failed", "disabled"].compactMap { state in
            counts[state].map { "\($0) \(ClaudeRuntimePanels.statusText(state, tools: 0).lowercased())" }
        }.joined(separator: ", ")
        let rows: [(String, String, String?)] = [
            ("version", String(localized: "Version"), status.version),
            ("session", String(localized: "Session ID"), status.sessionID),
            ("directory", String(localized: "Working directory"), ClaudeRuntimePanels.abbreviated(status.directory)),
            ("model", String(localized: "Model"), applied?["model"]?.string ?? settings?["effective"]?["model"]?.string),
            ("effort", String(localized: "Effort"), applied?["effort"]?.string),
            ("permission-mode", String(localized: "Permission mode"), status.permissionMode),
            ("output-style", String(localized: "Output style"), status.outputStyle),
            ("mcp", String(localized: "MCP servers"), list.isEmpty ? nil : mcp),
        ]
        let items = rows.compactMap { id, title, value in value.flatMap { $0.isEmpty ? nil : Item(id: id, title: title, subtitle: $0) } }
        return AgentPanel(id: ClaudeRuntimePanelKind.status.rawValue, title: String(localized: "Status"),
                          sections: [Section(id: "status", items: items)])
    }

    private static func limit(_ window: RuntimeJSON?, id: String, title: String) -> Item? {
        guard let window, let utilization = window["utilization"]?.number else { return nil }
        let used = String(localized: "\(Int(utilization.rounded()))% used")
        let reset = window["resets_at"]?.string.flatMap(date).map { String(localized: "Resets \($0.formatted(date: .abbreviated, time: .shortened))") }
        return Item(id: id, title: title, subtitle: [used, reset].compactMap(\.self).joined(separator: " · "))
    }

    private static func date(_ text: String) -> Date? {
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }

    private static func duration(_ milliseconds: Double?) -> String {
        Duration.milliseconds(Int64(milliseconds ?? 0)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
    }

    private static func sortedByTokens(_ list: [RuntimeJSON]?) -> [RuntimeJSON] {
        (list ?? []).sorted { ($0["tokens"]?.int ?? 0) > ($1["tokens"]?.int ?? 0) }
    }
}

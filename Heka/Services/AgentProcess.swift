import Darwin
import Foundation

enum AgentDetection: Equatable, Sendable {
    case integrated(AgentProcess)
    case generic(AgentDefinition)
}

struct AgentProcess: Equatable, Sendable {
    let agent: ConversationAgent
    let startedAt: Date
    let directory: String
    let sessionID: String?
    var transcriptPath: String? = nil
    var claudeStatus: String? = nil
    var skipsPermissions = false
    var launchOptions = AgentOptionsReport()
    var accountDirectory: String? = nil
    var pid: Int32 = 0

    var isRunning: Bool { isRunning(in: HostProcessTable()) }

    var processGroup: Int32? { processGroup(in: HostProcessTable()) }

    func isRunning(in table: some ProcessTable) -> Bool {
        pid > 0 && table.startDate(of: pid) == startedAt
    }

    func processGroup(in table: some ProcessTable) -> Int32? {
        guard isRunning(in: table) else { return nil }
        return table.processGroup(of: pid)
    }

    var resume: AgentResume? {
        guard let sessionID, AgentConversation.isValidSessionID(sessionID) else { return nil }
        return AgentResume(agent: agent, sessionID: sessionID, skipsPermissions: skipsPermissions, accountDirectory: accountDirectory)
    }

    var configDirectory: URL? {
        guard let transcriptPath else { return nil }
        let transcript = URL(fileURLWithPath: transcriptPath)
        return switch agent {
        case .claude: ClaudeTranscript.configDirectory(ofJournal: transcript)
        case .codex: (0..<5).reduce(transcript) { url, _ in url.deletingLastPathComponent() }
        case .copilot, .openCode: nil
        }
    }

    func transcriptTitle(pathMap: EnvironmentPathMap) -> String? {
        guard agent == .codex, let sessionID, let home = configDirectory, let transcriptPath else { return nil }
        let rollout = URL(fileURLWithPath: transcriptPath)
        let title = CodexRollout.titles(in: home.appendingPathComponent("session_index.jsonl"), pathMap: pathMap)[sessionID]
            ?? CodexRollout.read(rollout, pathMap: pathMap)?.firstPrompt
        return title.map { AgentConversation(agent: agent, sessionID: sessionID, title: $0, updatedAt: .now).shortTitle }
    }

    func keepingTranscript(of previous: AgentProcess?) -> AgentProcess {
        guard transcriptPath == nil, let previous, previous.agent == agent, previous.startedAt == startedAt,
              sessionID == nil || sessionID == previous.sessionID else { return self }
        return AgentProcess(agent: agent, startedAt: startedAt, directory: directory, sessionID: previous.sessionID,
                            transcriptPath: previous.transcriptPath, claudeStatus: claudeStatus ?? previous.claudeStatus,
                            skipsPermissions: skipsPermissions, launchOptions: launchOptions, accountDirectory: accountDirectory, pid: pid)
    }

    static func find(under shellPID: Int32, fallbackDirectory: String, previous: AgentProcess? = nil,
                     claudeConfig: URL? = nil, homes: AgentHomes? = nil, table: any ProcessTable = HostProcessTable()) -> AgentProcess? {
        if case .integrated(let process) = detect(under: shellPID, fallbackDirectory: fallbackDirectory, previous: previous, claudeConfig: claudeConfig,
                                                  homes: homes, matcher: .none, table: table) { return process }
        return nil
    }

    static func detect(under shellPID: Int32, fallbackDirectory: String, previous: AgentProcess? = nil, claudeConfig: URL? = nil,
                       homes: AgentHomes? = nil, matcher: AgentMatcher, table: any ProcessTable = HostProcessTable()) -> AgentDetection? {
        var pending = [shellPID]
        var visited: Set<Int32> = []
        while !pending.isEmpty, visited.count < 128 {
            let pid = pending.removeFirst()
            guard pid > 0, visited.insert(pid).inserted else { continue }
            let arguments = table.arguments(of: pid)
            let launchers = launcherNames(processName: table.name(of: pid), arguments: arguments)
            if let agent = agent(named: launchers) {
                if ConversationAgent.isUpdating(arguments) { continue }
                let homes = homes ?? .main()
                let claudeConfig = claudeConfig ?? homes.claudeConfig
                let startedAt = table.startDate(of: pid) ?? .distantPast
                let directory = table.hostDirectory(of: pid) ?? fallbackDirectory
                let config = agent == .claude ? processClaudeConfig(of: pid, in: table) ?? claudeConfig : claudeConfig
                let known = previous.flatMap { $0.agent == agent && $0.startedAt == startedAt ? $0 : nil }
                let lookup = SessionLookup(table: table, homes: homes, pids: subtree(of: pid, in: table), claudeConfig: config,
                                           previous: known, arguments: arguments, directory: directory, startedAt: startedAt)
                let session = resolveSession(of: agent, lookup)
                return .integrated(AgentProcess(agent: agent, startedAt: startedAt, directory: directory,
                                                sessionID: session.id, transcriptPath: session.path, claudeStatus: session.status,
                                                skipsPermissions: agent.skipsPermissions(in: arguments),
                                                launchOptions: agent == .claude ? AgentOptionsReport(launchArguments: arguments) : AgentOptionsReport(),
                                                accountDirectory: accountDirectory(of: agent, pid: pid, homes: homes, table: table), pid: pid))
            }
            if let definition = matcher.agent(named: launchers, arguments: arguments, executablePath: table.executablePath(of: pid)) { return .generic(definition) }
            pending += table.children(of: pid)
        }
        return nil
    }

    static func titles(for processes: [UUID: AgentProcess], conversations: [String: [AgentConversation]]) -> [UUID: String] {
        var titles: [UUID: String] = [:]
        var claimed: Set<String> = []
        for (terminalID, process) in processes {
            guard let sessionID = process.sessionID,
                  let conversation = conversations[process.directory]?.first(where: { $0.agent == process.agent && $0.sessionID == sessionID }) else { continue }
            titles[terminalID] = conversation.shortTitle
            claimed.insert(conversation.id)
        }
        let unresolved = processes.filter { titles[$0.key] == nil }.sorted { $0.value.startedAt > $1.value.startedAt }
        for (terminalID, process) in unresolved {
            let earliest = process.startedAt.addingTimeInterval(-2)
            let candidates = (conversations[process.directory] ?? []).filter { conversation in
                guard conversation.agent == process.agent, !claimed.contains(conversation.id) else { return false }
                guard process.sessionID == nil || conversation.sessionID == process.sessionID else { return false }
                return conversation.updatedAt >= earliest
            }
            guard let conversation = candidates.max(by: { $0.updatedAt < $1.updatedAt }) else { continue }
            titles[terminalID] = conversation.shortTitle
            claimed.insert(conversation.id)
        }
        return titles
    }

    static func agent(named names: [String]) -> ConversationAgent? {
        ConversationAgent.allCases.first { agent in names.contains(agent.rawValue) }
    }

    static func codexSessionID(inRolloutPath path: String) -> String? {
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard name.hasPrefix("rollout-"), name.hasSuffix(".jsonl") else { return nil }
        let identifier = String(name.dropLast(6).suffix(36))
        return UUID(uuidString: identifier) == nil ? nil : identifier
    }

    static func copilotSessionID(inPath path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)
        guard let index = components.firstIndex(of: "session-state"), index > 0, components[index - 1] == ".copilot",
              index + 1 < components.count else { return nil }
        return components[index + 1]
    }

    static func copilotJournalPath(inPath path: String) -> String? {
        let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let index = components.firstIndex(of: "session-state"), index + 1 < components.count,
              copilotSessionID(inPath: path) != nil else { return nil }
        return (components[...(index + 1)] + ["events.jsonl"]).joined(separator: "/")
    }

    static func agent(processName: String?, arguments: [String]) -> ConversationAgent? {
        agent(named: launcherNames(processName: processName, arguments: arguments))
    }

    static func launcherNames(processName: String?, arguments: [String]) -> [String] {
        let launchers = [processName, arguments.first].compactMap { $0 }.map(fileName)
        guard launchers.contains(where: isScriptHost), let script = arguments.dropFirst().first, script.contains("/") else { return launchers }
        return launchers + [fileName(script)]
    }

    private static func fileName(_ path: String) -> String {
        path.lastIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path
    }

    private static func isScriptHost(_ name: String) -> Bool {
        ["node", "bun", "deno", "sh", "bash", "zsh"].contains(name) || name.lowercased().hasPrefix("python")
    }

    private struct SessionLookup {
        let table: any ProcessTable
        let homes: AgentHomes
        let pids: [Int32]
        let claudeConfig: URL
        let previous: AgentProcess?
        let arguments: [String]
        let directory: String
        let startedAt: Date

        func openFile(where matches: (String) -> Bool) -> String? {
            let table = table
            return pids.lazy.flatMap { table.hostOpenFiles(of: $0) }.first(where: matches)
        }

        func environmentValues(of pid: Int32) -> [String: String] {
            Dictionary(table.commandLine(of: pid, includingEnvironment: true).environment.compactMap { entry -> (String, String)? in
                guard let separator = entry.firstIndex(of: "=") else { return nil }
                return (String(entry[..<separator]), String(entry[entry.index(after: separator)...]))
            }, uniquingKeysWith: { _, last in last })
        }

        func hostPath(_ path: String) -> String? {
            table.pathMap.hostPath(forContainer: path)
        }

        func confined(_ path: String?) -> String? {
            path.flatMap(table.pathMap.confinedHostPath)
        }

        var guestDirectory: String { table.pathMap.containerPath(forHost: directory) ?? directory }
    }

    private static func resolveSession(of agent: ConversationAgent, _ lookup: SessionLookup) -> (id: String?, path: String?, status: String?) {
        let pids = lookup.pids, previous = lookup.previous, arguments = lookup.arguments, startedAt = lookup.startedAt
        switch agent {
        case .claude:
            let sessions = lookup.claudeConfig.appendingPathComponent("sessions", isDirectory: true)
            let session = pids.lazy.compactMap { pid in
                lookup.table.pathMap.contents(of: sessions.appendingPathComponent("\(pid).json").path, limit: sessionFileLimit)
                    .flatMap { try? JSONDecoder().decode(ClaudeSession.self, from: $0) }
            }.first
            guard let session else { return (nil, nil, nil) }
            if previous?.agent == .claude, previous?.sessionID == session.sessionId, let known = previous?.transcriptPath,
               lookup.confined(known) == known, FileManager.default.fileExists(atPath: known) {
                return (session.sessionId, known, session.status)
            }
            let projects = lookup.claudeConfig.appendingPathComponent("projects", isDirectory: true)
            return (session.sessionId, lookup.confined(session.transcript(in: projects)?.path), session.status)
        case .codex:
            let rollout = lookup.confined(lookup.openFile { codexSessionID(inRolloutPath: $0) != nil })
            if let rollout { return (codexSessionID(inRolloutPath: rollout), rollout, nil) }
            if let previous, let path = previous.transcriptPath { return (previous.sessionID, path, nil) }
            let home = pids.first.flatMap { lookup.table.hostEnvironmentPath("CODEX_HOME", of: $0) }.map { URL(fileURLWithPath: $0) }
                ?? lookup.homes.codexHome
            let match = AgentSessionLocator.codex(home: home, directory: lookup.guestDirectory, startedAt: startedAt,
                                                 sessionID: AgentSessionLocator.explicitSession(in: arguments, agent: agent),
                                                 pathMap: lookup.table.pathMap)
            return (match?.id, match?.path, nil)
        case .copilot:
            let file = lookup.openFile { copilotSessionID(inPath: $0) != nil }
            return (file.flatMap(copilotSessionID(inPath:)), lookup.confined(file.flatMap(copilotJournalPath(inPath:))), nil)
        case .openCode:
            if let previous, let path = previous.transcriptPath { return (previous.sessionID, path, nil) }
            let values = pids.first.map(lookup.environmentValues) ?? [:]
            let data = values["XDG_DATA_HOME"].flatMap(lookup.hostPath)
                .map { URL(fileURLWithPath: $0).appendingPathComponent("opencode", isDirectory: true) } ?? lookup.homes.openCodeData
            let openDatabase = lookup.openFile {
                let name = URL(fileURLWithPath: $0).lastPathComponent
                return name.hasPrefix("opencode") && name.hasSuffix(".db")
            }
            let candidate = (values["OPENCODE_DB"].flatMap(lookup.hostPath) ?? openDatabase).map { URL(fileURLWithPath: $0) }
                ?? data.appendingPathComponent("opencode.db")
            guard let database = lookup.confined(candidate.path).map({ URL(fileURLWithPath: $0) }) else { return (nil, nil, nil) }
            let match = AgentSessionLocator.openCode(database: database, directory: lookup.guestDirectory, startedAt: startedAt,
                                                    sessionID: AgentSessionLocator.explicitSession(in: arguments, agent: agent),
                                                    pathMap: lookup.table.pathMap)
            return (match?.id, match?.path, nil)
        }
    }

    private static let sessionFileLimit = 1_048_576

    private struct ClaudeSession: Decodable {
        let sessionId: String
        let status: String?
        let cwd: String?

        func transcript(in projects: URL) -> URL? {
            guard let cwd, UUID(uuidString: sessionId) != nil else { return nil }
            return ClaudeTranscript.url(sessionID: sessionId, cwd: cwd, projects: projects)
        }
    }

    private static func subtree(of pid: Int32, in table: any ProcessTable) -> [Int32] {
        var result: [Int32] = []
        var pending = [pid]
        while let current = pending.popLast(), result.count < 128 {
            guard !result.contains(current) else { continue }
            result.append(current)
            pending += table.children(of: current)
        }
        return result
    }

    static func arguments(of pid: Int32) -> [String] {
        HostProcessTable().arguments(of: pid)
    }

    private static func accountDirectory(of agent: ConversationAgent, pid: Int32, homes: AgentHomes, table: any ProcessTable) -> String? {
        guard homes.isMain, let variable = agent.accountVariable, let value = table.hostEnvironmentPath(variable, of: pid) else { return nil }
        let root = WorkspaceDisk.applicationDirectory.appendingPathComponent("Accounts", isDirectory: true)
        return AgentAccountRules.isInside(value, root: root) ? value : nil
    }

    private static func processClaudeConfig(of pid: Int32, in table: any ProcessTable) -> URL? {
        table.hostEnvironmentPath("CLAUDE_CONFIG_DIR", of: pid).map { URL(fileURLWithPath: $0) }
    }
}

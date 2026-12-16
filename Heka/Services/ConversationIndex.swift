import Foundation
import Synchronization

actor ConversationIndex {
    static let shared = ConversationIndex()

    private struct Stamp: Equatable {
        let modified: Date
        let size: Int
    }

    private struct Cached<Value> {
        let stamp: Stamp
        let value: Value
    }

    private struct DirectoryListing {
        let modified: Date
        let rollouts: [URL]
        let directories: [URL]
    }

    struct RunningTimes: Sendable {
        var recheckDelay = Duration.seconds(15)
        var maximumAge = Duration.seconds(120)
    }

    private struct RunningCheck {
        let started: ContinuousClock.Instant
        let journals: [String: Date]
        let sessions: Set<String>

        var age: Duration { started.duration(to: .now) }

        func isCurrent(for journals: [String: Date], times: RunningTimes) -> Bool {
            guard age < times.maximumAge else { return false }
            return age < times.recheckDelay || (journals == self.journals && sessions.isEmpty)
        }
    }

    private struct RunningRun {
        let id = UUID()
        let started = ContinuousClock.now
        let task: Task<Set<String>?, Never>
    }

    nonisolated let homes: AgentHomes
    private let agents: Set<ConversationAgent>
    private let accountDirectory: String?
    private nonisolated let accountList = Mutex<[AgentAccount]>([])
    private var accountIndexes: [String: ConversationIndex] = [:]
    private var claudeCache: [String: Cached<ClaudeTranscript>] = [:]
    private var codexCache: [String: Cached<CodexRollout?>] = [:]
    private var codexListings: [String: DirectoryListing] = [:]
    private var codexTitles: Cached<[String: String]>?
    private var copilotCache: [String: Cached<CopilotWorkspace?>] = [:]
    private var copilotPromptCache: [String: Cached<String?>] = [:]
    private var openCodeCache: (stamps: [Stamp?], sessions: [OpenCodeSessions.Session])?
    private var runningChecks: [String: RunningCheck] = [:]
    private var runningRuns: [String: RunningRun] = [:]
    private let runningTimes: RunningTimes
    private let listRunningSessions: @Sendable (String) async -> Set<String>?

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
         environment: [String: String] = ProcessInfo.processInfo.environment,
         runningTimes: RunningTimes = RunningTimes(),
         listRunningSessions: @escaping @Sendable (String) async -> Set<String>? = ConversationIndex.runningClaudeSessions(at:)) {
        self.init(homes: .main(home: home, environment: environment), runningTimes: runningTimes, listRunningSessions: listRunningSessions)
    }

    init(homes: AgentHomes, runningTimes: RunningTimes = RunningTimes(), agents: Set<ConversationAgent> = Set(ConversationAgent.allCases),
         accountDirectory: String? = nil, listRunningSessions: @escaping @Sendable (String) async -> Set<String>?) {
        self.homes = homes
        self.agents = agents
        self.accountDirectory = accountDirectory
        self.runningTimes = runningTimes
        self.listRunningSessions = listRunningSessions
    }

    nonisolated var watchedDirectories: [String] {
        homes.watchedDirectories + accountList.withLock { $0 }.map(homes.watchedDirectory(of:))
    }

    func setAccounts(_ accounts: [AgentAccount]) {
        guard homes.isMain else { return }
        accountList.withLock { $0 = accounts }
        let wanted = Dictionary(accounts.map { ($0.directory, $0) }, uniquingKeysWith: { first, _ in first })
        accountIndexes = accountIndexes.filter { wanted[$0.key] != nil }
        for (directory, account) in wanted where accountIndexes[directory] == nil {
            accountIndexes[directory] = ConversationIndex(homes: homes.replacing(with: account), agents: [account.agent], accountDirectory: directory,
                                                          listRunningSessions: Self.runningCheck(of: account))
        }
    }

    private static func runningCheck(of account: AgentAccount) -> @Sendable (String) async -> Set<String>? {
        let directory = account.directory
        guard account.agent == .claude else { return { _ in [] } }
        return { await ConversationIndex.runningClaudeSessions(at: $0, configDirectory: directory) }
    }

    private var claudeConfig: URL { homes.claudeConfig }

    func load(at path: String, fresh: Bool) async -> [AgentConversation] {
        let conversations = await conversations(at: path)
        let journals = Dictionary(conversations.filter { $0.agent == .claude }.map { ($0.sessionID, $0.updatedAt) }, uniquingKeysWith: max)
        var active = await runningSessions(at: path, journals: journals, fresh: fresh)
        for index in accountIndexes.values where index.agents.contains(.claude) {
            let own = await index.ownConversations(at: path)
            let ownJournals = Dictionary(own.map { ($0.sessionID, $0.updatedAt) }, uniquingKeysWith: max)
            active.formUnion(await index.runningSessions(at: path, journals: ownJournals, fresh: fresh))
        }
        return conversations.map { conversation in
            var conversation = conversation
            conversation.isRunning = conversation.agent == .claude && active.contains(conversation.sessionID)
            return conversation
        }
    }

    func conversations(at path: String) async -> [AgentConversation] {
        var found = ownConversations(at: path)
        for index in accountIndexes.values { found += await index.ownConversations(at: path) }
        return found.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func ownConversations(at path: String) -> [AgentConversation] {
        let recorded = homes.lookupPath(forHost: path)
        let found = (agents.contains(.claude) ? claudeConversations(at: recorded) : []) + (agents.contains(.codex) ? codexConversations(at: recorded) : [])
            + (agents.contains(.copilot) ? copilotConversations(at: recorded) : []) + (agents.contains(.openCode) ? openCodeConversations(at: recorded) : [])
        guard let accountDirectory else { return found }
        return found.map { conversation in
            var conversation = conversation
            conversation.accountDirectory = accountDirectory
            return conversation
        }
    }

    static func samePath(_ recorded: String?, _ path: String) -> Bool {
        recorded?.compare(path, options: .caseInsensitive) == .orderedSame
    }

    private func claudeConversations(at path: String) -> [AgentConversation] {
        ClaudeTranscript.directories(for: path, in: claudeConfig.appendingPathComponent("projects", isDirectory: true)).flatMap { directory in
            let journals = Self.contents(of: directory).filter { $0.pathExtension == "jsonl" && isReadable($0) }
            Self.prune(&claudeCache, under: directory, keeping: journals)
            return journals.compactMap { url -> AgentConversation? in
                guard let stamp = Self.stamp(url) else { return nil }
                let transcript = claudeTranscript(url, stamp: stamp)
                guard Self.samePath(transcript.cwd, path), let title = transcript.title else { return nil }
                return AgentConversation(agent: .claude, sessionID: url.deletingPathExtension().lastPathComponent,
                                         title: title, updatedAt: stamp.modified)
            }
        }
    }

    private func claudeTranscript(_ url: URL, stamp: Stamp) -> ClaudeTranscript {
        let previous = claudeCache[url.path]
        if let previous, previous.stamp == stamp { return previous.value }
        let continued = previous.flatMap { $0.stamp.size <= stamp.size ? $0.value : nil }
        let transcript = ClaudeTranscript.read(url, continuing: continued, pathMap: homes.pathMap)
        claudeCache[url.path] = Cached(stamp: stamp, value: transcript)
        return transcript
    }

    private func codexConversations(at path: String) -> [AgentConversation] {
        let codex = homes.codexHome
        let sessions = homes.codexSessions
        let rollouts = rolloutFiles(in: sessions).filter(isReadable)
        Self.prune(&codexCache, under: sessions, keeping: rollouts)
        var found: [String: AgentConversation] = [:]
        var titles: [String: String]?
        for url in rollouts {
            if let known = codexCache[url.path]?.value ?? nil, !Self.samePath(known.cwd, path) { continue }
            guard let stamp = Self.stamp(url),
                  let rollout = cached(url, stamp: stamp, in: &codexCache, read: { CodexRollout.read(url, pathMap: homes.pathMap) }),
                  Self.samePath(rollout.cwd, path) else { continue }
            if titles == nil { titles = codexThreadNames(in: codex.appendingPathComponent("session_index.jsonl")) }
            if let existing = found[rollout.sessionID], existing.updatedAt >= stamp.modified { continue }
            let title = titles?[rollout.sessionID] ?? rollout.firstPrompt ?? String(localized: "Codex Conversation")
            found[rollout.sessionID] = AgentConversation(agent: .codex, sessionID: rollout.sessionID, title: title, updatedAt: stamp.modified)
        }
        return Array(found.values)
    }

    private func rolloutFiles(in sessions: URL) -> [URL] {
        var rollouts: [URL] = []
        var visited: Set<String> = []
        var pending = [sessions]
        while let directory = pending.popLast() {
            guard let listing = codexListing(of: directory) else { continue }
            visited.insert(directory.path)
            rollouts += listing.rollouts
            pending += listing.directories
        }
        codexListings = codexListings.filter { visited.contains($0.key) }
        return rollouts
    }

    private func codexListing(of directory: URL) -> DirectoryListing? {
        var directory = directory
        directory.removeAllCachedResourceValues()
        guard let values = try? directory.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]),
              values.isDirectory == true, let modified = values.contentModificationDate else { return nil }
        if let listing = codexListings[directory.path], listing.modified == modified { return listing }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        let directories = entries.filter { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return values?.isDirectory == true && values?.isPackage != true
        }
        let rollouts = entries.filter { $0.lastPathComponent.hasPrefix("rollout-") && $0.pathExtension == "jsonl" }
        let listing = DirectoryListing(modified: modified, rollouts: rollouts, directories: directories)
        codexListings[directory.path] = listing
        return listing
    }

    private func codexThreadNames(in index: URL) -> [String: String] {
        guard isReadable(index), let stamp = Self.stamp(index) else {
            codexTitles = nil
            return [:]
        }
        if let codexTitles, codexTitles.stamp == stamp { return codexTitles.value }
        let titles = CodexRollout.titles(in: index, pathMap: homes.pathMap)
        codexTitles = Cached(stamp: stamp, value: titles)
        return titles
    }

    private func copilotConversations(at path: String) -> [AgentConversation] {
        let sessions = homes.copilotSessions
        let directories = Self.contents(of: sessions)
        Self.prune(&copilotCache, under: sessions, keeping: directories.map { $0.appendingPathComponent("workspace.yaml") })
        Self.prune(&copilotPromptCache, under: sessions, keeping: directories.map { $0.appendingPathComponent("events.jsonl") })
        var found: [AgentConversation] = []
        for directory in directories {
            let workspaceURL = directory.appendingPathComponent("workspace.yaml")
            let events = directory.appendingPathComponent("events.jsonl")
            guard isReadable(workspaceURL), let workspaceStamp = Self.stamp(workspaceURL),
                  let workspace = cached(workspaceURL, stamp: workspaceStamp, in: &copilotCache, read: { CopilotWorkspace.read(workspaceURL, pathMap: homes.pathMap) }),
                  Self.samePath(workspace.cwd, path) else { continue }
            let eventsStamp = Self.stamp(events)
            var title = workspace.title
            if title == nil, let eventsStamp, isReadable(events) {
                title = cached(events, stamp: eventsStamp, in: &copilotPromptCache) { CopilotWorkspace.firstPrompt(in: events, pathMap: homes.pathMap) }
            }
            let updatedAt = max(workspaceStamp.modified, eventsStamp?.modified ?? .distantPast)
            found.append(AgentConversation(agent: .copilot, sessionID: directory.lastPathComponent,
                                           title: title ?? String(localized: "Copilot Conversation"), updatedAt: updatedAt))
        }
        return found
    }

    private func openCodeConversations(at path: String) -> [AgentConversation] {
        var found: [String: AgentConversation] = [:]
        for session in openCodeSessions() where Self.samePath(session.directory, path) {
            if let existing = found[session.id], existing.updatedAt >= session.updatedAt { continue }
            let title = ConversationTitle.clean(session.title) ?? String(localized: "OpenCode Conversation")
            found[session.id] = AgentConversation(agent: .openCode, sessionID: session.id, title: title, updatedAt: session.updatedAt)
        }
        return Array(found.values)
    }

    private func openCodeSessions() -> [OpenCodeSessions.Session] {
        let database = homes.openCodeDatabase
        guard isReadable(database) else { return [] }
        let stamps = [database, URL(fileURLWithPath: database.path + "-wal")].map(Self.stamp)
        if let openCodeCache, openCodeCache.stamps == stamps { return openCodeCache.sessions }
        guard let sessions = OpenCodeSessions.read(database, pathMap: homes.pathMap) else { return openCodeCache?.sessions ?? [] }
        openCodeCache = (stamps, sessions)
        return sessions
    }

    private func isReadable(_ url: URL) -> Bool {
        homes.isMain || homes.pathMap.confinedHostPath(url.path) != nil
    }

    private func cached<Value>(_ url: URL, stamp: Stamp, in cache: inout [String: Cached<Value>], read: () -> Value) -> Value {
        if let entry = cache[url.path], entry.stamp == stamp { return entry.value }
        let value = read()
        cache[url.path] = Cached(stamp: stamp, value: value)
        return value
    }

    private static func prune<Value>(_ cache: inout [String: Cached<Value>], under directory: URL, keeping urls: [URL]) {
        let prefix = directory.path + "/"
        let kept = Set(urls.map(\.path))
        cache = cache.filter { !$0.key.hasPrefix(prefix) || kept.contains($0.key) }
    }

    private static func contents(of directory: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey])) ?? []
    }

    private static func stamp(_ url: URL) -> Stamp? {
        var url = url
        url.removeAllCachedResourceValues()
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true, let modified = values.contentModificationDate else { return nil }
        return Stamp(modified: modified, size: values.fileSize ?? 0)
    }

    func runningSessions(at path: String, journals: [String: Date], fresh: Bool) async -> Set<String> {
        let previous = runningChecks[path]
        if !fresh, let previous, previous.isCurrent(for: journals, times: runningTimes) { return previous.sessions }
        let run = runningRun(at: path, joining: !fresh)
        let sessions = await run.task.value ?? previous?.sessions ?? []
        if runningRuns[path]?.id == run.id { runningRuns[path] = nil }
        record(RunningCheck(started: run.started, journals: journals, sessions: sessions), at: path)
        return sessions
    }

    private func runningRun(at path: String, joining: Bool) -> RunningRun {
        if joining, let run = runningRuns[path] { return run }
        let list = listRunningSessions
        let run = RunningRun(task: Task { await list(path) })
        runningRuns[path] = run
        return run
    }

    private func record(_ check: RunningCheck, at path: String) {
        runningChecks = runningChecks.filter { $0.value.age < runningTimes.maximumAge }
        if let current = runningChecks[path], current.started > check.started { return }
        runningChecks[path] = check
    }

    static func runningClaudeSessions(at path: String) async -> Set<String>? {
        await runningClaudeSessions(at: path, configDirectory: nil)
    }

    static func runningClaudeSessions(at path: String, configDirectory: String?) async -> Set<String>? {
        struct Session: Decodable {
            let sessionId: String
        }
        guard let claude = ReadCommand.executable("claude") else { return [] }
        let arguments = ["agents", "--json", "--cwd", path]
        let data = configDirectory == nil ? try? await ReadCommand.run(claude, arguments, at: path, timeout: 5)
            : try? await ReadCommand.run(URL(fileURLWithPath: "/usr/bin/env"), ["CLAUDE_CONFIG_DIR=\(configDirectory ?? "")", claude.path] + arguments, at: path, timeout: 5)
        guard let data,
              let sessions = try? JSONDecoder().decode([Session].self, from: data) else { return nil }
        return Set(sessions.map(\.sessionId))
    }
}

import Foundation
import Synchronization

extension AgentHomes {
    static func environment(_ target: EnvironmentTarget) -> AgentHomes {
        environment(hostHome: target.hostHome, pathMap: target.pathMap, variables: target.spec.variables)
    }

    static func `for`(environmentID: UUID, routing: EnvironmentRouting = .shared) -> AgentHomes {
        guard environmentID != HekaEnvironment.mainID else { return .main() }
        if let target = routing.target(for: environmentID) { return environment(target) }
        let home = EnvironmentDisk.home(for: environmentID)
        return environment(hostHome: home, pathMap: EnvironmentPathMap(hostHome: home.standardizedFileURL.path))
    }
}

extension ConversationIndex {
    private struct EnvironmentIndex: Sendable {
        let homes: AgentHomes
        let index: ConversationIndex
    }

    private static let environmentIndexes = Mutex<[UUID: EnvironmentIndex]>([:])

    static func `for`(_ environmentID: UUID) -> ConversationIndex {
        guard environmentID != HekaEnvironment.mainID else { return shared }
        let homes = AgentHomes.for(environmentID: environmentID)
        return environmentIndexes.withLock { indexes in
            if let existing = indexes[environmentID], existing.homes == homes { return existing.index }
            let index = ConversationIndex(homes: homes, listRunningSessions: runningClaudeSessions(in: environmentID, homes: homes))
            indexes[environmentID] = EnvironmentIndex(homes: homes, index: index)
            return index
        }
    }

    static func index(forHostPath path: String) -> ConversationIndex {
        EnvironmentRouting.shared.environmentID(forHostPath: path).map(Self.for) ?? shared
    }

    static func load(at path: String, fresh: Bool = false) async -> [AgentConversation] {
        await index(forHostPath: path).load(at: path, fresh: fresh)
    }

    static var watchedDirectories: [String] {
        shared.watchedDirectories + EnvironmentRouting.shared.targets.flatMap { AgentHomes.environment($0).watchedDirectories }
    }

    static func runningClaudeSessions(in environmentID: UUID, homes: AgentHomes,
                                      probes: ContainerProcessProbes = .shared) -> @Sendable (String) async -> Set<String>? {
        { path in
            guard probes.environmentIDs.contains(environmentID) else { return [] }
            guard let snapshot = probes.snapshot(for: environmentID) else { return nil }
            return ClaudeSessionFiles.running(in: homes.claudeSessions, cwd: homes.lookupPath(forHost: path), snapshot: snapshot,
                                              pathMap: homes.pathMap)
        }
    }
}

enum ClaudeSessionFiles {
    private struct Session: Decodable {
        let pid: Int32?
        let sessionId: String
        let cwd: String?
    }

    private static let sessionFileLimit = 1_048_576

    static func running(in directory: URL, cwd: String, snapshot: ProcessSnapshot, pathMap: EnvironmentPathMap) -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return Set(files.filter { $0.pathExtension == "json" }.compactMap { url -> String? in
            guard let pid = Int32(url.deletingPathExtension().lastPathComponent), let entry = snapshot.entries[pid],
                  AgentProcess.agent(processName: entry.name, arguments: entry.arguments) == .claude,
                  let data = pathMap.contents(of: url.path, limit: sessionFileLimit), let session = try? JSONDecoder().decode(Session.self, from: data),
                  session.pid == nil || session.pid == pid, ConversationIndex.samePath(session.cwd, cwd) else { return nil }
            return session.sessionId
        })
    }
}

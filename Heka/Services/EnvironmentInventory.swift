import Foundation

enum EnvironmentInventory {
    @concurrent static func report(home: URL) async -> EnvironmentDeletionReport {
        EnvironmentDeletionReport(homeSize: size(of: home), conversationCount: conversationCount(in: home),
                                  hasOpenCodeConversations: exists(home.appendingPathComponent(".local/share/opencode/opencode.db")),
                                  signIns: signIns(in: home), tools: tools(in: home), projects: projects(in: home))
    }

    static func size(of folder: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    static func conversationCount(in home: URL) -> Int {
        let claude = children(of: home.appendingPathComponent(".claude/projects", isDirectory: true))
            .flatMap(children(of:))
            .filter { $0.pathExtension == "jsonl" }
            .count
        let codex = files(under: home.appendingPathComponent(".codex/sessions", isDirectory: true))
            .filter { $0.lastPathComponent.hasPrefix("rollout-") && $0.pathExtension == "jsonl" }
            .count
        let copilot = children(of: home.appendingPathComponent(".copilot/session-state", isDirectory: true)).count
        return claude + codex + copilot
    }

    static func signIns(in home: URL) -> [EnvironmentDeletionReport.SignIn] {
        EnvironmentDeletionReport.SignIn.allCases.filter { signIn in
            switch signIn {
            case .claude: exists(home.appendingPathComponent(".claude/.credentials.json"))
            case .codex: exists(home.appendingPathComponent(".codex/auth.json"))
            case .gitHub: exists(home.appendingPathComponent(".config/gh/hosts.yml"))
            case .copilot: exists(home.appendingPathComponent(".copilot"))
            }
        }
    }

    static func tools(in home: URL) -> [String] {
        children(of: home.appendingPathComponent(".local/bin", isDirectory: true))
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func projects(in home: URL) -> [String] {
        children(of: home.appendingPathComponent("Developer", isDirectory: true))
            .filter { exists($0.appendingPathComponent(".git")) }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private static func children(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    private static func files(under folder: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return enumerator.compactMap { $0 as? URL }
    }
}

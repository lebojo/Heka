import Foundation

enum ClaudeRuntimeHistory {
    static let guestLimit = 134_217_728

    static func configDirectory(environment: [String: String]) -> URL {
        if let custom = environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
    }

    static func journal(sessionID: String, directory: String, configDirectory: URL) -> URL? {
        let projects = configDirectory.appendingPathComponent("projects")
        let name = sessionID + ".jsonl"
        let expected = projects.appendingPathComponent(encoded(directory)).appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: expected.path) { return expected }
        let folders = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
        return folders.lazy.map { $0.appendingPathComponent(name) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func encoded(_ directory: String) -> String {
        String(directory.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    static func events(in data: Data) -> [AgentRuntimeEvent] {
        var mapper = ClaudeRuntimeMapper()
        var events: [AgentRuntimeEvent] = []
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            guard let record = try? RuntimeJSON(data: Data(line)) else { continue }
            events += mapper.replay(record)
        }
        return events + mapper.finishReplay()
    }

    static func events(sessionID: String, directory: String, configDirectory: URL, read: (URL) -> Data?) -> [AgentRuntimeEvent] {
        guard let url = journal(sessionID: sessionID, directory: directory, configDirectory: configDirectory),
              let data = read(url) else { return [] }
        return events(in: data)
    }
}

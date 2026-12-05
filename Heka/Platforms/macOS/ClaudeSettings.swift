import Foundation

actor ClaudeSettings {
    private struct Cached {
        let modified: Date?
        let options: AgentOptionsReport
    }

    private static let fileLimit = 1_048_576

    private let files: [URL]
    private let pathMap: EnvironmentPathMap
    private var cache: [URL: Cached] = [:]

    init(configDirectory: URL, projectDirectory: String?, pathMap: EnvironmentPathMap = .identity) {
        files = Self.files(configDirectory: configDirectory, projectDirectory: projectDirectory)
        self.pathMap = pathMap
    }

    static func files(configDirectory: URL, projectDirectory: String?) -> [URL] {
        let project = projectDirectory.map { URL(fileURLWithPath: $0).appendingPathComponent(".claude") }
        return [project?.appendingPathComponent("settings.local.json"), project?.appendingPathComponent("settings.json"),
                configDirectory.appendingPathComponent("settings.json")].compactMap(\.self)
    }

    func agentOptions() -> AgentOptionsReport {
        files.reduce(AgentOptionsReport()) { options, file in options.filling(read(file)) }
    }

    private func read(_ file: URL) -> AgentOptionsReport {
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        if let cached = cache[file], cached.modified == modified { return cached.options }
        let options = modified == nil ? AgentOptionsReport() : Self.parse(file, pathMap: pathMap)
        cache[file] = Cached(modified: modified, options: options)
        return options
    }

    private static func parse(_ file: URL, pathMap: EnvironmentPathMap) -> AgentOptionsReport {
        guard let data = pathMap.contents(of: file.path, limit: fileLimit),
              let settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return AgentOptionsReport() }
        return AgentOptionsReport(model: (settings["model"] as? String).map(AgentModel.init(reported:)),
                                  effort: (settings["effortLevel"] as? String).flatMap { AgentEffort(rawValue: $0.lowercased()) })
    }
}

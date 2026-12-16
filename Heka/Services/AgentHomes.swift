import Foundation

struct AgentHomes: Equatable, Sendable {
    let home: URL
    let claudeConfig: URL
    let codexHome: URL
    let copilotHome: URL
    let openCodeData: URL
    let openCodeState: URL
    let pathMap: EnvironmentPathMap

    var isMain: Bool { pathMap.isIdentity }
    var claudeProjects: URL { claudeConfig.appendingPathComponent("projects", isDirectory: true) }
    var claudeSessions: URL { claudeConfig.appendingPathComponent("sessions", isDirectory: true) }
    var codexSessions: URL { codexHome.appendingPathComponent("sessions", isDirectory: true) }
    var copilotSessions: URL { copilotHome.appendingPathComponent("session-state", isDirectory: true) }
    var openCodeDatabase: URL { openCodeData.appendingPathComponent("opencode.db") }

    var watchedDirectories: [String] {
        [claudeProjects, codexSessions, copilotSessions, openCodeData].map(\.path)
    }

    func replacing(with account: AgentAccount) -> AgentHomes {
        let directory = URL(fileURLWithPath: account.directory, isDirectory: true)
        return AgentHomes(home: home, claudeConfig: account.agent == .claude ? directory : claudeConfig,
                          codexHome: account.agent == .codex ? directory : codexHome, copilotHome: copilotHome,
                          openCodeData: openCodeData, openCodeState: openCodeState, pathMap: pathMap)
    }

    func watchedDirectory(of account: AgentAccount) -> String {
        replacing(with: account).watchedDirectories[account.agent == .claude ? 0 : 1]
    }

    func lookupPath(forHost path: String) -> String {
        pathMap.containerPath(forHost: path) ?? path
    }

    static func main(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                     environment: [String: String] = ProcessInfo.processInfo.environment) -> AgentHomes {
        let resolved = resolve(home: home, variables: environment, pathMap: .identity)
        return AgentHomes(home: home, claudeConfig: ClaudeTranscript.configDirectory(home: home, environment: environment),
                          codexHome: resolved.codexHome, copilotHome: resolved.copilotHome,
                          openCodeData: resolved.openCodeData, openCodeState: resolved.openCodeState, pathMap: .identity)
    }

    static func environment(hostHome: URL, pathMap: EnvironmentPathMap, variables: [String: String] = [:]) -> AgentHomes {
        resolve(home: hostHome, variables: variables, pathMap: pathMap)
    }

    private static func resolve(home: URL, variables: [String: String], pathMap: EnvironmentPathMap) -> AgentHomes {
        func directory(_ key: String) -> URL? {
            guard let value = variables[key], value.hasPrefix("/"), let host = pathMap.hostPath(forContainer: value) else { return nil }
            return URL(fileURLWithPath: host, isDirectory: true)
        }
        let data = directory("XDG_DATA_HOME") ?? home.appendingPathComponent(".local/share", isDirectory: true)
        let state = directory("XDG_STATE_HOME") ?? home.appendingPathComponent(".local/state", isDirectory: true)
        return AgentHomes(home: home,
                          claudeConfig: directory("CLAUDE_CONFIG_DIR") ?? home.appendingPathComponent(".claude", isDirectory: true),
                          codexHome: directory("CODEX_HOME") ?? home.appendingPathComponent(".codex", isDirectory: true),
                          copilotHome: directory("COPILOT_HOME") ?? home.appendingPathComponent(".copilot", isDirectory: true),
                          openCodeData: data.appendingPathComponent("opencode", isDirectory: true),
                          openCodeState: state.appendingPathComponent("opencode", isDirectory: true),
                          pathMap: pathMap)
    }
}

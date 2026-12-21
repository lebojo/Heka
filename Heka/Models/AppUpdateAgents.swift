import Foundation
import Observation

@MainActor @Observable final class AppUpdateAgents {
    static let shared = AppUpdateAgents()

    static let checkInterval: TimeInterval = 24 * 60 * 60

    private(set) var latest: [String: String]
    private(set) var dismissed: [String: String]

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> Data
    @ObservationIgnored private let now: @MainActor () -> Date

    private enum Key {
        static let latest = "agentUpdates.latest"
        static let dismissed = "agentUpdates.dismissed"
        static let lastCheck = "agentUpdates.lastCheck."
    }

    init(defaults: UserDefaults = .standard,
         fetch: @escaping @Sendable (URL) async throws -> Data = { try await URLSession.shared.data(from: $0).0 },
         now: @escaping @MainActor () -> Date = Date.init) {
        self.defaults = defaults
        self.fetch = fetch
        self.now = now
        latest = defaults.dictionary(forKey: Key.latest) as? [String: String] ?? [:]
        dismissed = defaults.dictionary(forKey: Key.dismissed) as? [String: String] ?? [:]
    }

    func availableVersion(of agent: ConversationAgent, installed: String?) -> String? {
        guard let installed = installed.flatMap(AppUpdateVersion.init), let version = latest[agent.rawValue], dismissed[agent.rawValue] != version,
              let newest = AppUpdateVersion(version), installed < newest else { return nil }
        return version
    }

    func checkIfDue(_ agent: ConversationAgent) async {
        let key = Key.lastCheck + agent.rawValue
        if let lastCheck = defaults.object(forKey: key) as? Date, (0..<Self.checkInterval).contains(now().timeIntervalSince(lastCheck)) { return }
        defaults.set(now(), forKey: key)
        guard let data = try? await fetch(agent.latestReleaseURL), let release = try? JSONDecoder().decode(Release.self, from: data) else { return }
        latest[agent.rawValue] = release.version
        defaults.set(latest, forKey: Key.latest)
    }

    func dismiss(_ agent: ConversationAgent, version: String) {
        dismissed[agent.rawValue] = version
        defaults.set(dismissed, forKey: Key.dismissed)
    }

    private struct Release: Decodable {
        let version: String
    }
}

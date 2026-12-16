import Foundation
import Observation

@MainActor @Observable final class InstalledAgents {
    private(set) var agents: [ConversationAgent] = []
    private(set) var generic: [AgentDefinition] = []
    private(set) var lookupFailure: String?
    @ObservationIgnored private var custom: [AgentDefinition] = []
    @ObservationIgnored private var detectedAt: ContinuousClock.Instant?
    @ObservationIgnored private var attemptedAt: ContinuousClock.Instant?

    func refresh() async {
        guard Self.isOlder(detectedAt, than: .seconds(600)), Self.isOlder(attemptedAt, than: .seconds(60)) else { return }
        await reload()
    }

    func reload() async {
        attemptedAt = .now
        let lookedUp = custom
        do {
            let detected = try await Self.detect(custom: lookedUp)
            guard lookedUp == custom else {
                attemptedAt = nil
                return
            }
            detectedAt = .now
            lookupFailure = nil
            if agents != detected.agents { agents = detected.agents }
            if generic != detected.generic { generic = detected.generic }
        } catch {
            lookupFailure = String(localized: "Heka couldn’t look for the installed agents through your login shell: \(error.localizedDescription)")
        }
    }

    func setCustom(_ definitions: [AgentDefinition]) {
        guard definitions != custom else { return }
        custom = definitions
        guard detectedAt != nil else { return }
        Task { await reload() }
    }

    var launchable: [TerminalAgent] {
        agents.map(TerminalAgent.integrated) + generic.map { .generic($0.reference) }
    }

    var resumable: Set<String> {
        Set(generic.filter { $0.resumeCommand != nil }.map(\.id))
    }

    func definition(id: String) -> AgentDefinition? {
        generic.first { $0.id == id }
    }

    private static func isOlder(_ instant: ContinuousClock.Instant?, than interval: Duration) -> Bool {
        instant.map { $0.duration(to: .now) >= interval } ?? true
    }

    @concurrent private static func detect(custom: [AgentDefinition]) async throws -> (agents: [ConversationAgent], generic: [AgentDefinition]) {
        let definitions = AgentCatalog.agents.filter { catalogued in !custom.contains { $0.launcher == catalogued.launcher } } + custom
        let names = ConversationAgent.allCases.map(\.rawValue) + definitions.map { AgentLookup.name(of: $0.launcher) }
        let script = AgentLookup.script(for: names)
        let searchPath = await LoginShell.loadSearchPath()
        let shell = LoginShell.running(script, searchPath: searchPath)
        let output = try await CommandRunner.run(URL(fileURLWithPath: shell.executable), shell.arguments, at: NSHomeDirectory(),
                                                 timeout: 15, limit: 65_536, readOnly: true)
        let found = AgentLookup.installed(in: String(decoding: output, as: UTF8.self))
        return (ConversationAgent.allCases.filter { found.contains($0.rawValue) }, definitions.filter { found.contains(AgentLookup.name(of: $0.launcher)) })
    }
}

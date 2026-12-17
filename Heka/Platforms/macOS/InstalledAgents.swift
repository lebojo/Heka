import Foundation
import Observation

@MainActor @Observable final class InstalledAgents {
    struct Detected: Equatable, Sendable {
        var agents: [ConversationAgent] = []
        var generic: [AgentDefinition] = []
    }

    enum Lookup: Equatable, Sendable {
        case found(Detected)
        case environmentStopped(String)
    }

    private(set) var environmentID = HekaEnvironment.mainID
    private(set) var stoppedEnvironment: String?
    private(set) var lookupFailure: String?
    private var results: [UUID: Detected] = [:]
    @ObservationIgnored private var custom: [AgentDefinition] = []
    @ObservationIgnored private var containers: [UUID: String] = [:]
    @ObservationIgnored private var remoteHosts: [UUID: String] = [:]
    @ObservationIgnored private var detectedAt: [UUID: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var attemptedAt: [UUID: ContinuousClock.Instant] = [:]

    var agents: [ConversationAgent] { results[environmentID]?.agents ?? [] }
    var generic: [AgentDefinition] { results[environmentID]?.generic ?? [] }

    var host: Detected { results[HekaEnvironment.mainID] ?? Detected() }

    func detected(in id: UUID) -> Detected? { results[id] }

    func use(environment: HekaEnvironment) {
        containers[environment.id] = environment.isContainer ? environment.name : nil
        remoteHosts[environment.id] = environment.isSSH ? environment.name : nil
        if environment.id != environmentID {
            environmentID = environment.id
            stoppedEnvironment = nil
            lookupFailure = nil
        }
        if let host = remoteHosts[environment.id] {
            lookupFailure = String(localized: "Heka doesn’t look for installed agents on the SSH host “\(host)” yet. Type an agent’s command in a terminal on the host to start it.")
        }
    }

    func refresh() async {
        for id in environmentID == HekaEnvironment.mainID ? [environmentID] : [environmentID, HekaEnvironment.mainID] {
            guard Self.isOlder(detectedAt[id], than: .seconds(600)), Self.isOlder(attemptedAt[id], than: .seconds(60)) else { continue }
            await reload(of: id)
        }
    }

    func reload() async {
        await reload(of: environmentID)
    }

    private func reload(of id: UUID) async {
        guard remoteHosts[id] == nil else { return }
        attemptedAt[id] = .now
        let lookedUp = custom
        do {
            let lookup = try await Self.detect(custom: lookedUp, in: EnvironmentRouting.shared.target(for: id), container: containers[id])
            guard lookedUp == custom else {
                attemptedAt[id] = nil
                if id == environmentID { await reload(of: id) }
                return
            }
            let isCurrent = id == environmentID
            if isCurrent { lookupFailure = nil }
            switch lookup {
            case .found(let detected):
                if isCurrent { stoppedEnvironment = nil }
                detectedAt[id] = .now
                if results[id] != detected { results[id] = detected }
            case .environmentStopped(let name):
                if isCurrent { stoppedEnvironment = name }
                attemptedAt[id] = nil
            }
        } catch {
            if error is CancellationError { attemptedAt[id] = nil }
            guard id == environmentID, !(error is CancellationError) else { return }
            lookupFailure = String(localized: "Heka couldn’t look for the installed agents: \(error.localizedDescription)")
        }
    }

    func setCustom(_ definitions: [AgentDefinition]) {
        guard definitions != custom else { return }
        custom = definitions
        guard !detectedAt.isEmpty else { return }
        detectedAt = [:]
        attemptedAt = [:]
        Task { await refresh() }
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

    @concurrent private static func detect(custom: [AgentDefinition], in target: EnvironmentTarget?, container: String?) async throws -> Lookup {
        let definitions = AgentCatalog.agents.filter { catalogued in !custom.contains { $0.launcher == catalogued.launcher } } + custom
        let home = target == nil ? NSHomeDirectory() : EnvironmentPathMap.containerHome
        let probes = definitions.map { AgentLookup.probe(for: $0, home: home) }
        let script = AgentLookup.script(for: ConversationAgent.allCases.map(\.rawValue) + probes.filter(\.isPlain).map(\.name), probes: probes.filter { !$0.isPlain })
        let output: Data
        if target == nil, let container { return .environmentStopped(container) }
        if let target {
            guard let container = try await target.engine.inspect(target.containerName), container.isRunning else {
                return .environmentStopped(target.environment.name)
            }
            let shell = LoginShell.running(script, shell: LoginShell.isPOSIX(target.spec.shell) ? target.spec.shell : ContainerLaunch.scriptRunner)
            output = try await target.engine.run(target.exec([shell.executable] + shell.arguments, workingDirectory: EnvironmentPathMap.containerHome), timeout: 15)
        } else {
            let searchPath = await LoginShell.loadSearchPath()
            let shell = LoginShell.running(script, searchPath: searchPath)
            output = try await CommandRunner.run(URL(fileURLWithPath: shell.executable), shell.arguments, at: NSHomeDirectory(),
                                                 timeout: 15, limit: 65_536, readOnly: true)
        }
        let found = AgentLookup.installed(in: String(decoding: output, as: UTF8.self))
        return .found(Detected(agents: ConversationAgent.allCases.filter { found.contains($0.rawValue) },
                               generic: zip(definitions, probes).filter { found.contains($0.1.token) }.map(\.0)))
    }
}

import AppKit
import Foundation
import Observation

enum SSHStatus: Equatable, Sendable {
    case disconnected(String?)
    case connecting
    case connected(SSHHostFacts)
    case failed(SSHFailure)
    case untrusted(SSHHostKeyChallenge)

    var environmentState: EnvironmentState {
        switch self {
        case .disconnected: .stopped
        case .connecting: .starting
        case .connected: .running
        case .failed(let failure): .unavailable(failure.localizedDescription)
        case .untrusted(let challenge): .unavailable(SSHFailure.hostKeyUnknown(host: challenge.host).localizedDescription)
        }
    }

    var facts: SSHHostFacts? {
        if case .connected(let facts) = self { facts } else { nil }
    }
}

@MainActor @Observable final class SSHConnections {
    static let wakeProbeTimeout: TimeInterval = 8
    static let commandTimeout: TimeInterval = 20

    private(set) var statuses: [UUID: SSHStatus] = [:]
    private(set) var notices: [UUID: String] = [:]
    @ObservationIgnored private let runner: any SSHRunning
    @ObservationIgnored private let targets: SSHTargets
    @ObservationIgnored private let controlDirectory: () throws -> String
    @ObservationIgnored private var attempts: [UUID: Task<SSHHostFacts, Error>] = [:]
    @ObservationIgnored private var environments: [UUID: HekaEnvironment] = [:]
    @ObservationIgnored private var generations: [UUID: Int] = [:]
    @ObservationIgnored private var tmuxHosts: [UUID: Bool] = [:]
    @ObservationIgnored var stateChanged: @MainActor (UUID, EnvironmentState) -> Void = { _, _ in }

    init(runner: any SSHRunning = ProcessSSHRunner(), targets: SSHTargets = .shared,
         controlDirectory: @escaping () throws -> String = { try SSHControlDirectory.prepare() }) {
        self.runner = runner
        self.targets = targets
        self.controlDirectory = controlDirectory
    }

    func status(of id: UUID) -> SSHStatus { statuses[id] ?? .disconnected(nil) }

    func register(_ list: [HekaEnvironment]) {
        let ssh = list.filter(\.isSSH)
        environments = Dictionary(ssh.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        targets.setEnvironments(Set(environments.keys))
        for id in statuses.keys where environments[id] == nil { statuses[id] = nil }
    }

    func isConnecting(_ id: UUID) -> Bool { attempts[id] != nil }

    @discardableResult
    func connect(_ environment: HekaEnvironment) async throws -> SSHHostFacts {
        guard let spec = environment.ssh else { throw SSHFailure.invalidDestination(String(localized: "“\(environment.name)” isn’t an SSH host.")) }
        if let facts = status(of: environment.id).facts, targets.target(for: environment.id) != nil { return facts }
        if let running = attempts[environment.id] { return try await running.value }
        environments[environment.id] = environment
        let id = environment.id
        let generation = generations[id, default: 0]
        set(.connecting, for: id)
        let task = Task { try await self.establish(environment, spec: spec) }
        attempts[id] = task
        defer { if generations[id, default: 0] == generation { attempts[id] = nil } }
        do {
            let facts = try await task.value
            guard generations[id, default: 0] == generation else { throw CancellationError() }
            tmuxHosts[id] = facts.hasTmux
            set(.connected(facts), for: id)
            return facts
        } catch is CancellationError {
            if generations[id, default: 0] == generation { set(.disconnected(String(localized: "The connection was cancelled.")), for: id) }
            throw CancellationError()
        } catch let failure as SSHFailure {
            if generations[id, default: 0] == generation, !(failure.isHostKeyUnknown && isUntrusted(id)) { set(.failed(failure), for: id) }
            throw failure
        } catch {
            let failure = SSHFailure.failed(host: SSHDestination.host(of: spec.destination), detail: error.localizedDescription)
            if generations[id, default: 0] == generation { set(.failed(failure), for: id) }
            throw failure
        }
    }

    private func isUntrusted(_ id: UUID) -> Bool {
        if case .untrusted = status(of: id) { true } else { false }
    }

    func cancelConnection(_ id: UUID) {
        attempts[id]?.cancel()
    }

    func disconnect(_ id: UUID, reason: String? = nil) async {
        await closeControl(dropConnection(id, reason: reason))
    }

    func dropConnection(_ id: UUID, reason: String? = nil) -> SSHTransport? {
        generations[id, default: 0] += 1
        attempts[id]?.cancel()
        attempts[id] = nil
        let target = targets.target(for: id)
        targets.set(nil, for: id)
        set(.disconnected(reason), for: id)
        return target?.transport ?? environments[id].flatMap(transport(for:))
    }

    func closeControl(_ transport: SSHTransport?) async {
        guard let transport else { return }
        _ = try? await runner.run(transport.arguments(control: "exit"), executable: SSHTransport.executable, timeout: 5, limit: 4096)
    }

    func connectionLost(_ id: UUID, detail: String? = nil) {
        guard case .connected = status(of: id), let environment = environments[id], let spec = environment.ssh else { return }
        targets.set(nil, for: id)
        let host = SSHDestination.host(of: spec.destination)
        set(.disconnected(detail ?? SSHFailure.disconnected(host: host).localizedDescription), for: id)
    }

    func monitorWake() async {
        for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didWakeNotification).map({ _ in () }) {
            await verifyAfterWake()
        }
    }

    func verifyAfterWake() async {
        for (id, status) in statuses {
            guard case .connected = status, let target = targets.target(for: id) else { continue }
            if !(await isReachable(target)) { connectionLost(id, detail: String(localized: "The connection was lost while the Mac was asleep or offline.")) }
        }
    }

    func confirmLoss(_ id: UUID) async -> Bool {
        guard case .connected = status(of: id) else { return true }
        guard let target = targets.target(for: id) else { return true }
        if !target.usesTmux, await isReachable(target) { return false }
        connectionLost(id)
        return true
    }

    private func isReachable(_ target: SSHTarget) async -> Bool {
        for _ in 0..<2 {
            let result = try? await runner.run(target.transport.arguments(running: SSHShell.script("true")), executable: SSHTransport.executable,
                                               timeout: Self.wakeProbeTimeout, limit: 1024)
            if result?.status == 0 { return true }
        }
        return false
    }

    func disconnectAll() async {
        for id in Array(statuses.keys) where targets.target(for: id) != nil { await disconnect(id) }
    }

    func trustHostKey(of id: UUID) throws {
        guard case .untrusted(let challenge) = status(of: id) else {
            throw SSHHostKeyError.notPending(environments[id]?.name ?? id.uuidString)
        }
        try SSHHostKeys.append(challenge.keys, to: challenge.knownHostsPath)
        set(.disconnected(nil), for: id)
    }

    func run(_ command: String, in id: UUID, timeout: TimeInterval = SSHConnections.commandTimeout, limit: Int = 1_048_576) async throws -> String {
        guard let target = targets.target(for: id) else {
            throw SSHFailure.disconnected(host: environments[id].flatMap(\.ssh).map { SSHDestination.host(of: $0.destination) } ?? id.uuidString)
        }
        let result = try await runner.run(target.transport.arguments(running: command), executable: SSHTransport.executable, timeout: timeout, limit: limit)
        guard result.status == 0 else {
            let failure = SSHFailure.classify(status: result.status, message: result.message, host: target.transport.host)
            if result.status == SSHFailure.sshExitStatus { connectionLost(id, detail: failure.localizedDescription) }
            throw failure
        }
        return result.text
    }

    func closeSession(terminalID: UUID, in id: UUID) async {
        let session = SSHTmux.sessionName(for: terminalID)
        guard let target = targets.target(for: id) else {
            if environments[id] != nil, tmuxHosts[id] != false {
                notices[id] = String(localized: "Heka is disconnected from the host, so the tmux session \(session) of a closed terminal may keep running there. Connect again and delete the environment, or run tmux -L heka kill-session on the host, to remove it.")
            }
            return
        }
        guard target.usesTmux else { return }
        do {
            _ = try await run(SSHTmux.kill(session: session), in: id, timeout: 10, limit: 4096)
        } catch let failure as SSHFailure {
            if case .failed(_, let detail) = failure, SSHTmux.hasNoSession(detail) { return }
            notices[id] = String(localized: "Heka couldn’t close the tmux session \(session) on the host, so it keeps running there. \(failure.localizedDescription)")
        } catch {
            notices[id] = String(localized: "Heka couldn’t close the tmux session \(session) on the host, so it keeps running there. \(error.localizedDescription)")
        }
    }

    func leftoverSessions(in id: UUID) async throws -> [String] {
        SSHTmux.sessions(in: try await run(SSHTmux.listSessions(), in: id, timeout: 10, limit: 65_536))
    }

    func clearNotice(_ id: UUID) {
        notices[id] = nil
    }

    func forget(_ id: UUID) async {
        await disconnect(id)
        statuses[id] = nil
        notices[id] = nil
        environments[id] = nil
    }

    private func set(_ status: SSHStatus, for id: UUID) {
        guard statuses[id] != status else { return }
        statuses[id] = status
        stateChanged(id, status.environmentState)
    }

    private func transport(for environment: HekaEnvironment) -> SSHTransport? {
        guard let spec = environment.ssh, let directory = try? controlDirectory() else { return nil }
        return SSHTransport(spec: spec, controlDirectory: directory)
    }

    private func establish(_ environment: HekaEnvironment, spec: SSHSpec) async throws -> SSHHostFacts {
        if let problem = SSHDestination.problem(destination: spec.destination, port: spec.port) {
            throw SSHFailure.invalidDestination(problem.message)
        }
        let transport = SSHTransport(spec: spec, controlDirectory: try prepareControlDirectory(spec))
        let alive = (try? await runner.run(transport.arguments(control: "check"), executable: SSHTransport.executable, timeout: 5, limit: 4096))?.status == 0
        if !alive { _ = try? await runner.run(transport.arguments(control: "exit"), executable: SSHTransport.executable, timeout: 5, limit: 4096) }
        let result = try await runner.run(transport.arguments(running: SSHProbe.command), executable: SSHTransport.executable,
                                          timeout: SSHProbe.timeout, limit: SSHProbe.limit)
        try Task.checkCancellation()
        guard result.status == 0 else {
            let failure = SSHFailure.classify(status: result.status, message: result.message, host: transport.host)
            if failure.isHostKeyUnknown { throw try await challenge(for: transport, failure: failure, environmentID: environment.id) }
            throw failure
        }
        let facts = try SSHProbe.parse(result.text, host: transport.host)
        targets.set(SSHTarget(environment: environment, spec: spec, transport: transport, facts: facts), for: environment.id)
        return facts
    }

    private func prepareControlDirectory(_ spec: SSHSpec) throws -> String {
        do { return try controlDirectory() } catch {
            throw SSHFailure.failed(host: SSHDestination.host(of: spec.destination), detail: error.localizedDescription)
        }
    }

    private func challenge(for transport: SSHTransport, failure: SSHFailure, environmentID: UUID) async throws -> SSHFailure {
        let host = transport.host
        let configuration = try await runner.run(transport.configurationArguments(), executable: SSHTransport.executable, timeout: 10, limit: 65_536)
        guard configuration.status == 0, let resolved = SSHHostKeys.resolve(configuration: configuration.text) else {
            throw SSHHostKeyError.unresolved(host)
        }
        if let file = resolved.unusableKnownHosts { throw SSHHostKeyError.unusableKnownHosts(host: host, file: file) }
        if resolved.isProxied { throw SSHHostKeyError.proxied(host) }
        for file in resolved.knownHostsFiles where FileManager.default.fileExists(atPath: file) {
            let known = try await runner.run(["-F", resolved.entry, "-f", file], executable: SSHTransport.keyGen, timeout: 10, limit: 65_536)
            if known.status == 0 { throw SSHFailure.hostKeyChanged(host: host) }
        }
        let scan = try await runner.run(["-T", "8", "-p", String(resolved.port), "-t", "ed25519,ecdsa,rsa", "--", resolved.host],
                                        executable: SSHTransport.keyScan, timeout: SSHHostKeys.scanTimeout, limit: SSHHostKeys.scanLimit)
        let keys = SSHHostKeys.parseScan(scan.text, entry: resolved.entry)
        guard !keys.isEmpty else { throw SSHHostKeyError.noKeys(host) }
        try Task.checkCancellation()
        set(.untrusted(SSHHostKeyChallenge(host: host, knownHostsEntries: keys.map(\.line), keys: keys, knownHostsPath: resolved.knownHostsPath)),
            for: environmentID)
        return failure
    }
}

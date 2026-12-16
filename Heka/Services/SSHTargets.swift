import Foundation
import Synchronization

struct SSHTarget: Equatable, Sendable {
    let environment: HekaEnvironment
    let spec: SSHSpec
    let transport: SSHTransport
    let facts: SSHHostFacts

    var id: UUID { environment.id }
    var usesTmux: Bool { facts.hasTmux }

    func remoteDirectory(forHost path: String, placeholderHomes: [String]) -> String {
        guard let placeholder = placeholderHomes.first(where: { SSHRemotePath.isInside(path, $0) }),
              let normalized = SSHRemotePath.normalized(path), let home = SSHRemotePath.normalized(placeholder) else { return facts.home }
        let relative = normalized.dropFirst(home.count)
        return SSHRemotePath.normalized(facts.home + relative) ?? facts.home
    }
}

final class SSHTargets: Sendable {
    static let shared = SSHTargets()

    private struct State {
        var environments: Set<UUID> = []
        var targets: [UUID: SSHTarget] = [:]
    }

    private let state = Mutex(State())

    func isSSH(_ id: UUID) -> Bool { state.withLock { $0.environments.contains(id) } }

    func target(for id: UUID) -> SSHTarget? { state.withLock { $0.targets[id] } }

    func setEnvironments(_ ids: Set<UUID>) {
        state.withLock {
            $0.environments = ids
            $0.targets = $0.targets.filter { ids.contains($0.key) }
        }
    }

    func set(_ target: SSHTarget?, for id: UUID) {
        state.withLock { $0.targets[id] = target }
    }
}

final class SSHTerminalNotices: Sendable {
    static let shared = SSHTerminalNotices()

    private let shown = Mutex(Set<UUID>())

    func hasShown(_ id: UUID) -> Bool { shown.withLock { $0.contains(id) } }

    func markShown(_ id: UUID) -> String {
        shown.withLock { _ = $0.insert(id) }
        return String(localized: "tmux isn’t installed on this host, so this session ends when the connection drops. Install tmux there to keep terminals running through sleep and network changes.")
    }
}

import Foundation
import Synchronization

struct EnvironmentTarget: Sendable {
    let environment: HekaEnvironment
    let spec: ContainerSpec
    let engine: any ContainerEngine
    let pathMap: EnvironmentPathMap
    let hostHome: URL

    var id: UUID { environment.id }
    var containerName: String { spec.containerName }

    func exec(_ command: [String], workingDirectory: String? = nil, environment variables: [ContainerExec.Variable] = [],
              interactive: Bool = false, tty: Bool = false, user: String? = ContainerSpec.user) -> ContainerExec {
        ContainerExec(container: containerName, command: command, user: user, workingDirectory: workingDirectory,
                      environment: variables, interactive: interactive, tty: tty)
    }
}

enum EnvironmentRoutingError: LocalizedError, Equatable {
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let name): String(localized: "The environment “\(name)” isn’t available. Open Settings › Environments to start it or check its state.")
        }
    }
}

final class EnvironmentRouting: Sendable {
    typealias Starter = @Sendable (UUID) async throws -> Void

    static let shared = EnvironmentRouting()

    private struct State {
        var targets: [UUID: EnvironmentTarget] = [:]
        var starter: Starter?
    }

    private let environmentsDirectory: String
    private let state = Mutex(State())

    init(applicationDirectory: URL = WorkspaceDisk.applicationDirectory) {
        environmentsDirectory = EnvironmentDisk.environmentsDirectory(in: applicationDirectory).standardizedFileURL.path
    }

    func update(_ targets: [EnvironmentTarget]) {
        state.withLock { $0.targets = Dictionary(targets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
    }

    func setStarter(_ starter: Starter?) {
        state.withLock { $0.starter = starter }
    }

    var targets: [EnvironmentTarget] {
        state.withLock { $0.targets.values.sorted { $0.id.uuidString < $1.id.uuidString } }
    }

    func target(for id: UUID) -> EnvironmentTarget? {
        guard id != HekaEnvironment.mainID else { return nil }
        return state.withLock { $0.targets[id] }
    }

    func environmentID(forHostPath path: String) -> UUID? {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        let prefix = environmentsDirectory + "/"
        guard standardized.hasPrefix(prefix) else { return nil }
        let components = standardized.dropFirst(prefix.count).split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard components.count >= 2, components[1] == "home", let id = UUID(uuidString: String(components[0])) else { return nil }
        return id
    }

    func target(forHostPath path: String) -> EnvironmentTarget? {
        environmentID(forHostPath: path).flatMap(target(for:))
    }

    func ensureRunning(_ id: UUID) async throws {
        guard id != HekaEnvironment.mainID else { return }
        let starter = state.withLock { $0.starter }
        guard let starter else {
            throw EnvironmentRoutingError.unavailable(target(for: id)?.environment.name ?? id.uuidString)
        }
        try await starter(id)
    }
}

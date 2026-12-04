import Foundation
import os

final class FakeContainerEngine: ContainerEngine {
    enum Operation: Hashable, Sendable {
        case version, serviceStatus, list, inspect, imageExists, pull, create, start, stop, delete, run, createNetwork, deleteNetwork
    }

    enum Call: Equatable, Sendable {
        case version
        case serviceStatus
        case list
        case inspect(String)
        case imageExists(String)
        case pull(String)
        case create(ContainerCreation)
        case start(String)
        case stop(String)
        case delete(String, force: Bool)
        case run(ContainerExec)
        case createNetwork(String)
        case deleteNetwork(String)

        var operation: Operation {
            switch self {
            case .version: .version
            case .serviceStatus: .serviceStatus
            case .list: .list
            case .inspect: .inspect
            case .imageExists: .imageExists
            case .pull: .pull
            case .create: .create
            case .start: .start
            case .stop: .stop
            case .delete: .delete
            case .run: .run
            case .createNetwork: .createNetwork
            case .deleteNetwork: .deleteNetwork
            }
        }
    }

    struct Container: Equatable, Sendable {
        var creation: ContainerCreation
        var isRunning = false
        var ipv4Address: String? = nil

        var summary: ContainerSummary {
            ContainerSummary(name: creation.name, state: isRunning ? "running" : "stopped", isRunning: isRunning,
                             ipv4Address: ipv4Address, image: creation.image, labels: creation.labels)
        }
    }

    private struct State: Sendable {
        var version: ContainerVersion
        var serviceStatus: ContainerServiceStatus
        var images: Set<String>
        var containers: [String: Container] = [:]
        var networks: Set<String> = []
        var failures: [Operation: ContainerEngineError] = [:]
        var scriptedRuns: [[String]: [Result<Data, ContainerEngineError>]] = [:]
        var pullProgress = ["Fetching image", "Unpacking", "Done"]
        var calls: [Call] = []
        var nextAddress = 2
    }

    let executable: URL
    private let state: OSAllocatedUnfairLock<State>

    init(executable: URL = URL(fileURLWithPath: "/usr/local/bin/container"),
         version: ContainerVersion = ContainerVersion(major: 1, minor: 7, patch: 1),
         serviceStatus: ContainerServiceStatus = .running,
         images: Set<String> = [ContainerSpec.defaultImage]) {
        self.executable = executable
        state = OSAllocatedUnfairLock(initialState: State(version: version, serviceStatus: serviceStatus, images: images))
    }

    var calls: [Call] { state.withLock { $0.calls } }

    var operations: [Operation] { calls.map(\.operation) }

    var images: Set<String> { state.withLock { $0.images } }

    var networks: Set<String> { state.withLock { $0.networks } }

    var containers: [String: Container] { state.withLock { $0.containers } }

    func container(_ name: String) -> Container? { state.withLock { $0.containers[name] } }

    func resetCalls() { state.withLock { $0.calls = [] } }

    func setVersion(_ version: ContainerVersion) { state.withLock { $0.version = version } }

    func setServiceStatus(_ status: ContainerServiceStatus) { state.withLock { $0.serviceStatus = status } }

    func setPullProgress(_ lines: [String]) { state.withLock { $0.pullProgress = lines } }

    func addImage(_ reference: String) { state.withLock { _ = $0.images.insert(reference) } }

    func fail(_ operation: Operation, with error: ContainerEngineError = .commandFailed(command: "fake", exitCode: 1, detail: "Scripted failure")) {
        state.withLock { $0.failures[operation] = error }
    }

    func succeed(_ operation: Operation) { state.withLock { $0.failures[operation] = nil } }

    func script(_ command: [String], output: String) { script(command, result: .success(Data(output.utf8))) }

    func script(_ command: [String], failure: ContainerEngineError) { script(command, result: .failure(failure)) }

    func script(_ command: [String], result: Result<Data, ContainerEngineError>) {
        state.withLock { $0.scriptedRuns[command, default: []].append(result) }
    }

    func version() async throws -> ContainerVersion {
        try record(.version) { $0.version }
    }

    func serviceStatus() async throws -> ContainerServiceStatus {
        try record(.serviceStatus) { $0.serviceStatus }
    }

    func list() async throws -> [ContainerSummary] {
        try record(.list) { state in
            try Self.requireService(state)
            return state.containers.values.map(\.summary).sorted { $0.name < $1.name }
        }
    }

    func inspect(_ name: String) async throws -> ContainerSummary? {
        try record(.inspect(name)) { state in
            try Self.requireService(state)
            return state.containers[name]?.summary
        }
    }

    func imageExists(_ reference: String) async throws -> Bool {
        try record(.imageExists(reference)) { state in
            try Self.requireService(state)
            return state.images.contains(reference)
        }
    }

    func pull(_ reference: String, progress: @escaping @Sendable (String) -> Void) async throws {
        let lines = try record(.pull(reference)) { state in
            try Self.requireService(state)
            _ = try ContainerArguments.pull(reference)
            state.images.insert(reference)
            return state.pullProgress
        }
        lines.forEach(progress)
    }

    func create(_ creation: ContainerCreation) async throws {
        try record(.create(creation)) { state in
            try Self.requireService(state)
            _ = try ContainerArguments.create(creation)
            guard state.containers[creation.name] == nil else { throw Self.failure("container \(creation.name) already exists") }
            if let network = creation.network, !state.networks.contains(network) { throw Self.failure("network \(network) not found") }
            state.images.insert(creation.image)
            state.containers[creation.name] = Container(creation: creation)
        }
    }

    func start(_ name: String) async throws {
        try record(.start(name)) { state in
            try Self.requireService(state)
            guard var container = state.containers[name] else { throw Self.failure("container \(name) not found") }
            guard !container.isRunning else { return }
            container.isRunning = true
            container.ipv4Address = "192.168.64.\(state.nextAddress)"
            state.nextAddress += 1
            state.containers[name] = container
        }
    }

    func stop(_ name: String, timeout: TimeInterval) async throws {
        try record(.stop(name)) { state in
            try Self.requireService(state)
            guard state.containers[name] != nil else { throw Self.failure("container \(name) not found") }
            state.containers[name]?.isRunning = false
            state.containers[name]?.ipv4Address = nil
        }
    }

    func delete(_ name: String, force: Bool) async throws {
        try record(.delete(name, force: force)) { state in
            try Self.requireService(state)
            guard let container = state.containers[name] else { throw Self.failure("container \(name) not found") }
            guard force || !container.isRunning else { throw Self.failure("container \(name) is running") }
            state.containers[name] = nil
        }
    }

    func run(_ exec: ContainerExec, timeout: TimeInterval) async throws -> Data {
        try record(.run(exec)) { state in
            try Self.requireService(state)
            _ = try ContainerArguments.exec(exec)
            guard let container = state.containers[exec.container] else { throw Self.failure("container \(exec.container) not found") }
            guard container.isRunning else { throw Self.failure("container \(exec.container) is not running") }
            guard var queue = state.scriptedRuns[exec.command], let next = queue.first else { return Data() }
            if queue.count > 1 { queue.removeFirst() }
            state.scriptedRuns[exec.command] = queue
            return try next.get()
        }
    }

    func createNetwork(_ name: String) async throws {
        try record(.createNetwork(name)) { state in
            try Self.requireService(state)
            guard state.networks.insert(name).inserted else { throw Self.failure("network \(name) already exists") }
        }
    }

    func deleteNetwork(_ name: String) async throws {
        try record(.deleteNetwork(name)) { state in
            try Self.requireService(state)
            guard state.networks.remove(name) != nil else { throw Self.failure("network \(name) not found") }
        }
    }

    private func record<Value: Sendable>(_ call: Call, _ body: (inout State) throws -> Value) throws -> Value {
        try state.withLockUnchecked { state in
            state.calls.append(call)
            if let failure = state.failures[call.operation] { throw failure }
            return try body(&state)
        }
    }

    private static func requireService(_ state: State) throws {
        guard state.serviceStatus == .running else { throw failure("the container system service is not running") }
    }

    private static func failure(_ detail: String) -> ContainerEngineError {
        .commandFailed(command: "fake", exitCode: 1, detail: detail)
    }
}

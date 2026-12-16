import Foundation
import Observation

enum EnvironmentLifecycleError: LocalizedError, Equatable {
    case notReady(String)
    case notContainer(String)
    case bootstrapFailed(String)
    case trashFailed(path: String, detail: String)
    case cancelled
    case stopping(String)
    case deleting(String)

    var errorDescription: String? {
        switch self {
        case .notReady(let detail):
            String(localized: "Environments aren’t ready. \(detail)")
        case .notContainer(let name):
            String(localized: "“\(name)” isn’t a container environment.")
        case .bootstrapFailed(let detail):
            String(localized: "The environment started, but Heka couldn’t install its basic tools. \(detail)")
        case .trashFailed(let path, let detail):
            String(localized: "Heka couldn’t move the environment’s folder to the Trash, so the environment was kept: \(path)\n\(detail)")
        case .cancelled:
            String(localized: "Stopped before it finished. The environment stays in the list: start it again or delete it.")
        case .stopping(let name):
            String(localized: "“\(name)” is stopping. Start it again once it has stopped.")
        case .deleting(let name):
            String(localized: "“\(name)” is being deleted.")
        }
    }
}

@MainActor @Observable final class EnvironmentController {
    typealias ServiceStarter = @Sendable (URL) async throws -> Void

    static let refreshInterval: Duration = .seconds(5)
    static let stopTimeout: TimeInterval = 10
    nonisolated static let serviceStartTimeout: TimeInterval = 600
    nonisolated static let serviceOutputLimit = 1_048_576

    private struct BringUp {
        let token: UUID
        let task: Task<Void, Error>
    }

    let store: EnvironmentStore
    let ssh: SSHConnections
    let applicationDirectory: URL
    private(set) var operations: [UUID: EnvironmentOperation] = [:]
    private(set) var serviceStart = EnvironmentServiceStart.idle
    private(set) var templateReports: [UUID: EnvironmentTemplateReport] = [:]
    private(set) var containerFingerprints: [UUID: String] = [:]
    private(set) var containerSpecFingerprints: [UUID: String] = [:]
    private(set) var unmountableVolumes: Set<UUID> = []
    @ObservationIgnored private let engineFactory: (URL) -> any ContainerEngine
    @ObservationIgnored private let facts: () -> SystemFacts
    @ObservationIgnored private let routing: EnvironmentRouting
    @ObservationIgnored private let serviceStarter: ServiceStarter
    @ObservationIgnored let trashItem: (URL) throws -> Void
    @ObservationIgnored let hostHome: URL
    @ObservationIgnored private var engine: (any ContainerEngine)?
    @ObservationIgnored private var bringUps: [UUID: BringUp] = [:]
    @ObservationIgnored private var bootstrapped: Set<UUID> = []
    @ObservationIgnored private var availabilityCheck: Task<Void, Never>?
    @ObservationIgnored private var stopping: Set<UUID> = []
    @ObservationIgnored private var deleting: Set<UUID> = []
    @ObservationIgnored private var templateCopies: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored var environmentDeleted: @MainActor (UUID) -> Void = { _ in }

    init(store: EnvironmentStore,
         engineFactory: @escaping (URL) -> any ContainerEngine = { ContainerCLIEngine(executable: $0) },
         facts: @escaping () -> SystemFacts = { SystemFacts.current() },
         routing: EnvironmentRouting = .shared,
         ssh: SSHConnections = SSHConnections(),
         applicationDirectory: URL = WorkspaceDisk.applicationDirectory,
         serviceStarter: @escaping ServiceStarter = { try await EnvironmentController.startService(executable: $0) },
         trashItem: @escaping (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
         hostHome: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.store = store
        self.ssh = ssh
        self.engineFactory = engineFactory
        self.facts = facts
        self.routing = routing
        self.applicationDirectory = applicationDirectory
        self.serviceStarter = serviceStarter
        self.trashItem = trashItem
        self.hostHome = hostHome
        routing.setStarter { [weak self] id in
            guard let self else { throw EnvironmentRoutingError.unavailable(id.uuidString) }
            try await self.ensureRunning(id)
        }
        ssh.stateChanged = { [weak self] id, state in self?.setState(state, for: id) }
        publishTargets()
        observeConfiguration()
    }

    var hasContainerEnvironments: Bool { store.environments.contains(where: \.isContainer) }

    var hasRunningEnvironments: Bool {
        !bringUps.isEmpty || store.environments.contains { ($0.isContainer || $0.isSSH) && [.running, .starting, .stopping].contains(store.state(of: $0.id)) }
    }

    func isWorking(_ id: UUID) -> Bool { operations[id]?.isActive == true }

    func homeFolder(for id: UUID) -> URL { EnvironmentDisk.home(for: id, in: applicationDirectory) }

    func needsRestart(_ id: UUID) -> Bool {
        guard let stored = containerFingerprints[id], let environment = store.configuration.environment(id),
              let mounts = try? currentMounts(of: environment) else { return false }
        return stored != EnvironmentMounts.fingerprint(mounts) || specChanged(environment, stored: containerSpecFingerprints[id])
    }

    func prepareAvailability() async {
        let facts = facts()
        store.isSupportedSystem = facts.isAppleSilicon && facts.osMajorVersion >= EnvironmentSupport.minimumOSMajor
        guard hasContainerEnvironments, store.availability == nil else { return }
        await refreshAvailability()
    }

    func refreshAvailability() async {
        if let availabilityCheck {
            await availabilityCheck.value
            return
        }
        let check = Task { await self.checkAvailability() }
        availabilityCheck = check
        await check.value
        availabilityCheck = nil
    }

    func refreshStates() async {
        let environments = store.environments.filter(\.isContainer)
        guard !environments.isEmpty, let availability = store.availability else { return }
        guard availability.isReady, let engine else {
            markUnavailable(availability)
            return
        }
        do {
            apply(try await engine.list(), to: environments)
        } catch is CancellationError {
            return
        } catch {
            let rechecked = await EnvironmentSupport.availability(facts: facts(), engine: engineFactory)
            store.availability = rechecked
            if !rechecked.isReady { markUnavailable(rechecked) }
        }
    }

    func monitorStates() async {
        while !Task.isCancelled {
            if hasContainerEnvironments, store.availability?.isReady == true { await refreshStates() }
            do { try await Task.sleep(for: Self.refreshInterval) } catch { return }
        }
    }

    func startService() async {
        guard !serviceStart.isStarting else { return }
        guard let executable = facts().containerExecutable else {
            await refreshAvailability()
            return
        }
        serviceStart = .starting
        do {
            try await serviceStarter(executable)
            serviceStart = .idle
        } catch {
            serviceStart = .failed(error.localizedDescription)
        }
        await refreshAvailability()
    }

    nonisolated static func startService(executable: URL) async throws {
        _ = try await CommandRunner.output(executable, ContainerArguments.systemStart, at: "/", timeout: serviceStartTimeout,
                                           limit: serviceOutputLimit, readOnly: false, overflow: .truncate)
    }

    func add(name: String, symbol: SidebarSymbol? = nil, tint: SidebarTint? = nil, image: String = ContainerSpec.defaultImage,
             cpus: Int? = nil, memory: String? = nil, skipsPermissions: Bool? = nil, variables: [String: String] = [:],
             template: EnvironmentTemplate = .clean) throws -> HekaEnvironment {
        _ = try readyEngine()
        let reference = image.trimmingCharacters(in: .whitespacesAndNewlines)
        var environment = HekaEnvironment(containerNamed: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                          image: reference.isEmpty ? ContainerSpec.defaultImage : reference, symbol: symbol, tint: tint)
        guard var spec = environment.container else { throw EnvironmentLifecycleError.notContainer(environment.name) }
        spec.cpus = cpus
        spec.memory = memory.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        spec.skipsPermissions = skipsPermissions
        spec.variables = variables
        environment.kind = .container(spec)
        _ = try ContainerArguments.create(ContainerCreation(name: spec.containerName, image: spec.image, cpus: spec.cpus,
                                                            memory: spec.memory, environment: spec.variables))
        try store.add(environment)
        setState(.missing, for: environment.id)
        publishTargets()
        do {
            try EnvironmentDisk.prepareHome(for: environment.id, in: applicationDirectory)
        } catch {
            operations[environment.id] = EnvironmentOperation(phase: .creating, error: error.localizedDescription)
            throw error
        }
        if template != .clean { copyTemplate(template, into: environment.id) }
        return environment
    }

    func update(_ environment: HekaEnvironment) throws {
        if environment.isSSH {
            try updateSSH(environment)
            return
        }
        guard let spec = environment.container else { throw EnvironmentLifecycleError.notContainer(environment.name) }
        _ = try ContainerArguments.create(ContainerCreation(name: spec.containerName, image: spec.image, cpus: spec.cpus,
                                                            memory: spec.memory, environment: spec.variables))
        try store.update(environment)
    }

    @discardableResult
    func create(name: String, symbol: SidebarSymbol? = nil, tint: SidebarTint? = nil, image: String = ContainerSpec.defaultImage,
                cpus: Int? = nil, memory: String? = nil, skipsPermissions: Bool? = nil, variables: [String: String] = [:],
                template: EnvironmentTemplate = .clean) async throws -> HekaEnvironment {
        if store.availability?.isReady != true { await refreshAvailability() }
        let environment = try add(name: name, symbol: symbol, tint: tint, image: image, cpus: cpus, memory: memory,
                                  skipsPermissions: skipsPermissions, variables: variables, template: template)
        try await start(environment.id)
        return environment
    }

    func ensureRunning(_ id: UUID) async throws {
        if let remote = sshEnvironment(id) {
            try await ssh.connect(remote)
            return
        }
        try await bringUp(id).value
    }

    func start(_ id: UUID) async throws {
        if let remote = sshEnvironment(id) {
            try await withTaskCancellationHandler { try await ssh.connect(remote) } onCancel: { Task { @MainActor in self.ssh.cancelConnection(id) } }
            return
        }
        let task = try await bringUp(id)
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    func cancelOperation(_ id: UUID) {
        bringUps[id]?.task.cancel()
        ssh.cancelConnection(id)
    }

    func clearError(_ id: UUID) {
        guard operations[id]?.isActive == false else { return }
        operations[id] = nil
    }

    func stop(_ id: UUID) async throws {
        if sshEnvironment(id) != nil {
            await ssh.disconnect(id)
            return
        }
        let environment = try containerEnvironment(id)
        stopping.insert(id)
        defer { stopping.remove(id) }
        await cancelBringUp(id)
        guard let spec = environment.container else { return }
        do {
            let engine = try readyEngine()
            begin(.stopping, for: id)
            setState(.stopping, for: id)
            if let current = try await engine.inspect(spec.containerName) {
                if current.isRunning { try await engine.stop(spec.containerName, timeout: Self.stopTimeout) }
                setState(.stopped, for: id)
            } else {
                setState(.missing, for: id)
            }
            operations[id] = nil
        } catch {
            await recordFailure(error, for: id)
            throw error
        }
    }

    func restart(_ id: UUID) async throws {
        try await stop(id)
        try await start(id)
    }

    func delete(_ id: UUID, keepHome: Bool) async throws {
        if sshEnvironment(id) != nil {
            try await deleteSSH(id)
            return
        }
        let environment = try containerEnvironment(id)
        guard !store.isReadOnly else {
            throw WorkspaceError(message: store.loadError ?? String(localized: "The environments can’t be changed because their file couldn’t be read."))
        }
        deleting.insert(id)
        defer { deleting.remove(id) }
        await cancelBringUp(id)
        await templateCopies[id]?.value
        begin(.deleting, for: id)
        do {
            try await deleteContainer(of: environment)
            if !keepHome { try trashRoot(of: id) }
            try store.remove(id)
        } catch {
            await recordFailure(error, for: id)
            throw error
        }
        operations[id] = nil
        containerFingerprints[id] = nil
        containerSpecFingerprints[id] = nil
        bootstrapped.remove(id)
        publishTargets()
        environmentDeleted(id)
    }

    func stopAll(timeout: Duration = .seconds(10)) async {
        await ssh.disconnectAll()
        let ids = Set(store.environments.filter(\.isContainer).map(\.id))
        stopping.formUnion(ids)
        defer { stopping.subtract(ids) }
        let cancelled = bringUps.values.map(\.task)
        for task in cancelled { task.cancel() }
        guard let engine, store.availability?.isReady == true else { return }
        let names = Set(store.environments.compactMap(\.container?.containerName))
        let believedRunning = store.environments.filter { store.state(of: $0.id) != .stopped && store.state(of: $0.id) != .missing }
            .compactMap(\.container?.containerName)
        guard !names.isEmpty else { return }
        let stopTimeout = Self.stopTimeout
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for task in cancelled { _ = await task.result }
                let listed = try? await engine.list()
                let running = listed.map { $0.filter { $0.isRunning && names.contains($0.name) }.map(\.name) } ?? believedRunning
                await withTaskGroup(of: Void.self) { stops in
                    for name in running { stops.addTask { try? await engine.stop(name, timeout: stopTimeout) } }
                }
            }
            group.addTask { try? await Task.sleep(for: timeout) }
            await group.next()
            group.cancelAll()
        }
        for environment in store.environments where environment.isContainer && store.state(of: environment.id).isRunning {
            setState(.stopped, for: environment.id)
        }
    }

    func deletionReport(for id: UUID) async -> EnvironmentDeletionReport {
        if sshEnvironment(id) != nil { return await sshDeletionReport(for: id) }
        var report = await EnvironmentInventory.report(home: homeFolder(for: id))
        report.sharedVolumes = store.configuration.sharedVolumes(for: id).map(\.name)
        return report
    }

    private func checkAvailability() async {
        let facts = facts()
        let availability = await EnvironmentSupport.availability(facts: facts, engine: engineFactory)
        engine = facts.containerExecutable.map(engineFactory)
        store.availability = availability
        publishTargets()
        if availability.isReady { await refreshStates() } else { markUnavailable(availability) }
    }

    private func bringUp(_ id: UUID) async throws -> Task<Void, Error> {
        try requireIdle(try containerEnvironment(id))
        if let running = bringUps[id] { return running.task }
        if store.availability?.isReady != true { await refreshAvailability() }
        try requireIdle(try containerEnvironment(id))
        if let running = bringUps[id] { return running.task }
        _ = try readyEngine()
        let token = UUID()
        let task = Task { @MainActor in
            defer { self.finishBringUp(id, token: token) }
            do {
                try await self.performBringUp(id)
                self.operations[id] = nil
            } catch {
                await self.recordFailure(error, for: id)
                throw error
            }
        }
        bringUps[id] = BringUp(token: token, task: task)
        return task
    }

    private func finishBringUp(_ id: UUID, token: UUID) {
        if bringUps[id]?.token == token { bringUps[id] = nil }
    }

    private func cancelBringUp(_ id: UUID) async {
        guard let running = bringUps[id] else { return }
        running.task.cancel()
        _ = await running.task.result
    }

    private func requireIdle(_ environment: HekaEnvironment) throws {
        if deleting.contains(environment.id) { throw EnvironmentLifecycleError.deleting(environment.name) }
        if stopping.contains(environment.id) { throw EnvironmentLifecycleError.stopping(environment.name) }
    }

    private func copyTemplate(_ template: EnvironmentTemplate, into id: UUID) {
        let source = hostHome
        let target = homeFolder(for: id)
        let variables = ProcessInfo.processInfo.environment
        templateCopies[id] = Task {
            let report = await Self.apply(template, from: source, to: target, environment: variables)
            if !report.isEmpty { templateReports[id] = report }
            templateCopies[id] = nil
        }
    }

    @concurrent nonisolated private static func apply(_ template: EnvironmentTemplate, from source: URL, to target: URL,
                                                      environment: [String: String]) async -> EnvironmentTemplateReport {
        template.apply(from: source, to: target, environment: environment)
    }

    private func performBringUp(_ id: UUID) async throws {
        await templateCopies[id]?.value
        let environment = try containerEnvironment(id)
        guard let spec = environment.container else { throw EnvironmentLifecycleError.notContainer(environment.name) }
        let engine = try readyEngine()
        publishTargets()
        let mounts = try currentMounts(of: environment)
        let fingerprint = EnvironmentMounts.fingerprint(mounts)
        begin(.starting, for: id)
        setState(.starting, for: id)
        var existing = try await engine.inspect(spec.containerName)
        try Task.checkCancellation()
        if let current = existing, !current.isRunning,
           current.labels[EnvironmentMounts.fingerprintLabel] != fingerprint
            || specChanged(environment, stored: current.labels[EnvironmentMounts.specLabel]) {
            begin(.creating, for: id)
            try await engine.delete(spec.containerName, force: false)
            bootstrapped.remove(id)
            existing = nil
        }
        if existing == nil {
            try await createContainer(environment, spec: spec, mounts: mounts, engine: engine)
        }
        try Task.checkCancellation()
        if existing?.isRunning != true {
            begin(.starting, for: id)
            try await engine.start(spec.containerName)
        }
        setState(.running, for: id)
        setFingerprints(existing?.labels ?? EnvironmentMounts.labels(for: environment, mounts: mounts), for: id)
        try await bootstrapIfNeeded(id, container: spec.containerName, engine: engine)
    }

    private func createContainer(_ environment: HekaEnvironment, spec: ContainerSpec, mounts: [ContainerMount],
                                 engine: any ContainerEngine) async throws {
        let id = environment.id
        try EnvironmentDisk.prepareHome(for: id, in: applicationDirectory)
        try Task.checkCancellation()
        if try await !engine.imageExists(spec.image) {
            begin(.pullingImage(nil), for: id)
            try await engine.pull(spec.image) { [weak self] line in
                Task { @MainActor in self?.reportPull(line, for: id) }
            }
        }
        try Task.checkCancellation()
        begin(.creating, for: id)
        bootstrapped.remove(id)
        try await engine.create(ContainerCreation(name: spec.containerName, image: spec.image, mounts: mounts, cpus: spec.cpus,
                                                  memory: spec.memory, environment: spec.variables,
                                                  forwardsSSHAgent: spec.forwardsSSHAgent,
                                                  labels: EnvironmentMounts.labels(for: environment, mounts: mounts)))
    }

    private func bootstrapIfNeeded(_ id: UUID, container: String, engine: any ContainerEngine) async throws {
        guard !bootstrapped.contains(id) else { return }
        try Task.checkCancellation()
        let marker = try await engine.run(EnvironmentBootstrap.markerExec(container: container), timeout: EnvironmentBootstrap.markerTimeout)
        if EnvironmentBootstrap.needsBootstrap(marker: marker) {
            begin(.bootstrapping, for: id)
            do {
                _ = try await engine.run(EnvironmentBootstrap.exec(container: container), timeout: EnvironmentBootstrap.timeout)
            } catch let error as ContainerEngineError {
                throw EnvironmentLifecycleError.bootstrapFailed(error.localizedDescription)
            }
        }
        bootstrapped.insert(id)
    }

    private func deleteContainer(of environment: HekaEnvironment) async throws {
        guard let spec = environment.container, let availability = store.availability else { return }
        switch availability {
        case .unsupportedHardware, .unsupportedOS, .cliMissing:
            return
        case .cliTooOld, .serviceStopped, .failed:
            throw EnvironmentLifecycleError.notReady(availability.message)
        case .ready:
            guard let engine, try await engine.inspect(spec.containerName) != nil else { return }
            try await engine.delete(spec.containerName, force: true)
        }
    }

    private func trashRoot(of id: UUID) throws {
        let root = EnvironmentDisk.root(for: id, in: applicationDirectory)
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        do {
            try trashItem(root)
        } catch {
            throw EnvironmentLifecycleError.trashFailed(path: root.path, detail: error.localizedDescription)
        }
    }

    private func recordFailure(_ error: Error, for id: UUID) async {
        let message = error is CancellationError ? EnvironmentLifecycleError.cancelled.localizedDescription : error.localizedDescription
        operations[id] = EnvironmentOperation(phase: operations[id]?.phase ?? .starting, error: message)
        await refreshState(of: id)
    }

    private func refreshState(of id: UUID) async {
        guard let spec = store.configuration.environment(id)?.container, let engine, store.availability?.isReady == true else { return }
        do {
            let summary = try await engine.inspect(spec.containerName)
            setState(summary.map { $0.isRunning ? .running : .stopped } ?? .missing, for: id)
            setFingerprints(summary?.labels, for: id)
        } catch {
            setState(.stopped, for: id)
        }
    }

    private func apply(_ listed: [ContainerSummary], to environments: [HekaEnvironment]) {
        let byName = Dictionary(listed.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        for environment in environments {
            guard let spec = environment.container, bringUps[environment.id] == nil, !isWorking(environment.id) else { continue }
            let summary = byName[spec.containerName]
            setState(summary.map { $0.isRunning ? .running : .stopped } ?? .missing, for: environment.id)
            setFingerprints(summary?.labels, for: environment.id)
        }
    }

    private func markUnavailable(_ availability: EnvironmentAvailability) {
        for environment in store.environments where environment.isContainer && bringUps[environment.id] == nil && !isWorking(environment.id) {
            setState(.unavailable(availability.message), for: environment.id)
        }
    }

    private func publishTargets() {
        ssh.register(store.environments)
        let volumes = mountableVolumes()
        let unmountable = Set(store.sharedVolumes.map(\.id)).subtracting(volumes.map(\.id))
        if unmountableVolumes != unmountable { unmountableVolumes = unmountable }
        guard let engine else {
            routing.update([])
            return
        }
        routing.update(store.environments.compactMap { environment in
            guard let spec = environment.container else { return nil }
            return EnvironmentTarget(environment: environment, spec: spec, engine: engine,
                                     pathMap: store.pathMap(for: environment.id, sharedVolumes: volumes), hostHome: store.home(for: environment.id))
        })
    }

    private func mountableVolumes() -> [SharedVolume] {
        SharedVolumeFolders.mountable(store.sharedVolumes, applicationDirectory: applicationDirectory, hostHome: hostHome)
    }

    private func observeConfiguration() {
        withObservationTracking {
            _ = store.configuration
            _ = store.availability
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.publishTargets()
                self?.observeConfiguration()
            }
        }
    }

    private func containerEnvironment(_ id: UUID) throws -> HekaEnvironment {
        guard let environment = store.configuration.environment(id) else { throw EnvironmentRoutingError.unavailable(id.uuidString) }
        guard environment.isContainer else { throw EnvironmentLifecycleError.notContainer(environment.name) }
        return environment
    }

    private func readyEngine() throws -> any ContainerEngine {
        guard let availability = store.availability else {
            throw EnvironmentLifecycleError.notReady(String(localized: "Heka hasn’t checked the container tool yet."))
        }
        guard availability.isReady, let engine else { throw EnvironmentLifecycleError.notReady(availability.message) }
        return engine
    }

    private func currentMounts(of environment: HekaEnvironment) throws -> [ContainerMount] {
        try EnvironmentMounts.mounts(for: environment, sharedVolumes: mountableVolumes(), applicationDirectory: applicationDirectory)
    }

    private func begin(_ phase: EnvironmentOperation.Phase, for id: UUID) {
        operations[id] = EnvironmentOperation(phase: phase)
    }

    private func reportPull(_ line: String, for id: UUID) {
        guard let operation = operations[id], operation.isActive, case .pullingImage = operation.phase else { return }
        operations[id] = EnvironmentOperation(phase: .pullingImage(line))
    }

    private func setState(_ state: EnvironmentState, for id: UUID) {
        if store.states[id] != state { store.states[id] = state }
    }

    private func setFingerprints(_ labels: [String: String]?, for id: UUID) {
        let mounts = labels.map { $0[EnvironmentMounts.fingerprintLabel] ?? "" }
        let spec = labels?[EnvironmentMounts.specLabel]
        if containerFingerprints[id] != mounts { containerFingerprints[id] = mounts }
        if containerSpecFingerprints[id] != spec { containerSpecFingerprints[id] = spec }
    }

    private func specChanged(_ environment: HekaEnvironment, stored: String?) -> Bool {
        guard let stored, let spec = environment.container else { return false }
        return stored != EnvironmentMounts.specFingerprint(spec)
    }
}

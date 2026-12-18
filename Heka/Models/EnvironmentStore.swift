import Foundation
import Observation

@MainActor @Observable final class EnvironmentStore {
    static let activeEnvironmentKey = "environments.active"

    private(set) var configuration = EnvironmentConfiguration()
    var states: [UUID: EnvironmentState] = [:]
    var availability: EnvironmentAvailability?
    var isSupportedSystem = false
    var activeEnvironmentID = HekaEnvironment.mainID {
        didSet {
            if environment(activeEnvironmentID) == nil { activeEnvironmentID = HekaEnvironment.mainID }
            defaults.set(activeEnvironmentID.uuidString, forKey: Self.activeEnvironmentKey)
        }
    }
    private(set) var persistenceError: String?
    private(set) var loadError: String?
    private(set) var hasUnsavedChanges = false
    @ObservationIgnored var activeAgentCount: @MainActor (UUID) -> Int = { _ in 0 }
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var persistedRevision: UInt64 = 0
    @ObservationIgnored private var failedRevision: UInt64 = 0
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults
    private let writer: EnvironmentWriter
    private var canSave = true
    let fileURL: URL
    let applicationDirectory: URL

    init(fileURL: URL = EnvironmentDisk.fileURL, defaults: UserDefaults = .standard) {
        self.fileURL = fileURL
        self.defaults = defaults
        applicationDirectory = fileURL.deletingLastPathComponent()
        writer = EnvironmentWriter(fileURL: fileURL)
        do { configuration = try EnvironmentDisk.load(from: fileURL) }
        catch {
            canSave = false
            loadError = String(localized: "Couldn’t read the environments. The original file was preserved: \(fileURL.path)\n\(error.localizedDescription)")
        }
        activeEnvironmentID = storedActiveEnvironmentID
    }

    var isReadOnly: Bool { !canSave }

    var canCreateEnvironment: Bool { availability?.isReady != false && !isReadOnly }

    var canCreateWorkspace: Bool { !isReadOnly }

    var environments: [HekaEnvironment] { configuration.environments }

    var showsContainers: Bool { (availability?.isFeatureVisible ?? isSupportedSystem) || configuration.environments.contains(where: \.isContainer) }

    func offers(_ kind: NewEnvironmentKind) -> Bool { !kind.needsContainerTool || showsContainers }

    var localWorkspaces: [HekaEnvironment] { configuration.environments.filter(\.isLocal) }

    var volumeEnvironments: [HekaEnvironment] { allEnvironments.filter { !$0.isLocal && !$0.isSSH } }

    var sharedVolumes: [SharedVolume] { configuration.sharedVolumes }

    var allEnvironments: [HekaEnvironment] { [.main] + configuration.environments }

    var activeEnvironment: HekaEnvironment { environment(activeEnvironmentID) ?? .main }

    var summaries: [EnvironmentSummary] {
        allEnvironments.map { EnvironmentSummary(environment: $0, state: state(of: $0.id), activeAgents: activeAgentCount($0.id)) }
    }

    private var storedActiveEnvironmentID: UUID {
        guard let stored = defaults.string(forKey: Self.activeEnvironmentKey).flatMap(UUID.init(uuidString:)),
              environment(stored) != nil else { return HekaEnvironment.mainID }
        return stored
    }

    func retryLoading() {
        guard isReadOnly else { return }
        do {
            configuration = try EnvironmentDisk.load(from: fileURL)
            canSave = true
            loadError = nil
            activeEnvironmentID = storedActiveEnvironmentID
        } catch {
            loadError = String(localized: "The environments are still unreadable. The original file is kept: \(fileURL.path)\n\(error.localizedDescription)")
        }
    }

    func environment(_ id: UUID) -> HekaEnvironment? {
        id == HekaEnvironment.mainID ? .main : configuration.environment(id)
    }

    func executionID(of id: UUID) -> UUID {
        environment(id)?.executionID ?? id
    }

    func state(of id: UUID) -> EnvironmentState {
        guard id != HekaEnvironment.mainID else { return .running }
        guard let environment = configuration.environment(id) else { return .missing }
        guard !environment.runsOnThisMac else { return .running }
        return states[id] ?? .stopped
    }

    func home(for id: UUID) -> URL {
        guard executionID(of: id) != HekaEnvironment.mainID else { return FileManager.default.homeDirectoryForCurrentUser }
        return EnvironmentDisk.home(for: id, in: applicationDirectory)
    }

    func pathMap(for id: UUID, sharedVolumes: [SharedVolume]? = nil) -> EnvironmentPathMap {
        guard executionID(of: id) != HekaEnvironment.mainID else { return .identity }
        guard configuration.environment(id)?.isContainer == true else { return .unreachable }
        let volumes = (sharedVolumes ?? configuration.sharedVolumes).map { volume in
            var volume = volume
            volume.hostPath = WorkspacePath.canonical(URL(fileURLWithPath: volume.hostPath))
            return volume
        }
        return EnvironmentPathMap(hostHome: WorkspacePath.canonical(home(for: id)), environmentID: id, sharedVolumes: volumes)
    }

    func add(_ environment: HekaEnvironment) throws {
        try requireWritable()
        guard configuration.environment(environment.id) == nil else { throw WorkspaceError(message: String(localized: "This environment already exists.")) }
        try validate(environment)
        configuration.environments.append(environment)
        save()
    }

    func update(_ environment: HekaEnvironment) throws {
        try requireWritable()
        guard let index = configuration.environments.firstIndex(where: { $0.id == environment.id }) else { throw Self.environmentNotFound }
        try validate(environment)
        configuration.environments[index] = environment
        save()
    }

    @discardableResult
    func remove(_ id: UUID) throws -> HekaEnvironment {
        try requireWritable()
        guard let index = configuration.environments.firstIndex(where: { $0.id == id }) else { throw Self.environmentNotFound }
        let removed = configuration.environments.remove(at: index)
        for volume in configuration.sharedVolumes.indices { configuration.sharedVolumes[volume].access[id] = nil }
        states[id] = nil
        if activeEnvironmentID == id { activeEnvironmentID = HekaEnvironment.mainID }
        save()
        return removed
    }

    func move(_ id: UUID, by offset: Int) throws {
        try requireWritable()
        guard let index = configuration.environments.firstIndex(where: { $0.id == id }) else { throw Self.environmentNotFound }
        let target = min(max(index + offset, 0), configuration.environments.count - 1)
        guard target != index else { return }
        configuration.environments.insert(configuration.environments.remove(at: index), at: target)
        save()
    }

    func add(_ volume: SharedVolume) throws {
        try requireWritable()
        guard !configuration.sharedVolumes.contains(where: { $0.id == volume.id }) else {
            throw WorkspaceError(message: String(localized: "This shared volume already exists."))
        }
        configuration.sharedVolumes.append(try validated(volume))
        save()
    }

    func update(_ volume: SharedVolume) throws {
        try requireWritable()
        guard let index = configuration.sharedVolumes.firstIndex(where: { $0.id == volume.id }) else { throw Self.volumeNotFound }
        configuration.sharedVolumes[index] = try validated(volume)
        save()
    }

    @discardableResult
    func removeSharedVolume(_ id: UUID) throws -> SharedVolume {
        try requireWritable()
        guard let index = configuration.sharedVolumes.firstIndex(where: { $0.id == id }) else { throw Self.volumeNotFound }
        let removed = configuration.sharedVolumes.remove(at: index)
        save()
        return removed
    }

    func setAccess(_ access: SharedVolumeAccess?, to volumeID: UUID, for environmentID: UUID) throws {
        guard var volume = configuration.sharedVolumes.first(where: { $0.id == volumeID }) else { throw Self.volumeNotFound }
        volume.access[environmentID] = access
        try update(volume)
    }

    func flushPersistence() async throws {
        pendingSave?.cancel()
        pendingSave = nil
        try await persistSnapshot()
    }

    private static var environmentNotFound: WorkspaceError { WorkspaceError(message: String(localized: "Environment not found.")) }

    private static var volumeNotFound: WorkspaceError { WorkspaceError(message: String(localized: "Shared volume not found.")) }

    private func requireWritable() throws {
        guard canSave else {
            throw WorkspaceError(message: loadError ?? String(localized: "The environments can’t be changed because their file couldn’t be read."))
        }
    }

    private func validate(_ environment: HekaEnvironment) throws {
        guard !environment.isMain else { throw WorkspaceError(message: String(localized: "This Mac can’t be changed.")) }
        let name = environment.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceError(message: String(localized: "The environment name can’t be empty.")) }
        let others = allEnvironments.filter { $0.id != environment.id }
        guard !others.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw WorkspaceError(message: String(localized: "An environment named “\(name)” already exists."))
        }
        if let spec = environment.ssh, let problem = SSHDestination.problem(destination: spec.destination, port: spec.port) {
            throw WorkspaceError(message: problem.message)
        }
        guard let spec = environment.container else { return }
        guard ContainerArguments.isValidName(spec.containerName),
              !others.contains(where: { $0.container?.containerName == spec.containerName }) else {
            throw WorkspaceError(message: String(localized: "Invalid container name: \(spec.containerName)"))
        }
        guard ContainerArguments.isValidImage(spec.image) else {
            throw WorkspaceError(message: String(localized: "Invalid image reference: \(spec.image)"))
        }
    }

    private func validated(_ volume: SharedVolume) throws -> SharedVolume {
        guard SharedVolume.isValidName(volume.name) else {
            throw WorkspaceError(message: String(localized: "A shared volume name can’t be empty or contain “/”, “,” or “:”."))
        }
        guard !configuration.sharedVolumes.contains(where: { $0.id != volume.id && $0.name.caseInsensitiveCompare(volume.name) == .orderedSame }) else {
            throw WorkspaceError(message: String(localized: "A shared volume named “\(volume.name)” already exists."))
        }
        guard volume.hostPath.hasPrefix("/"), !volume.hostPath.contains(",") else {
            throw WorkspaceError(message: String(localized: "Mounted paths must be absolute and can’t contain a comma: \(volume.hostPath)"))
        }
        var volume = volume
        volume.access = volume.access.filter { environment($0.key) != nil }
        return volume
    }

    private func save() {
        guard canSave else { return }
        revision += 1
        hasUnsavedChanges = true
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            try? await self?.persistSnapshot()
        }
    }

    private func persistSnapshot() async throws {
        guard canSave, hasUnsavedChanges else { return }
        let requestedRevision = revision
        let snapshot = configuration
        do {
            try await writer.write(snapshot, revision: requestedRevision)
            persistedRevision = max(persistedRevision, requestedRevision)
            hasUnsavedChanges = revision > persistedRevision
            if requestedRevision >= failedRevision { persistenceError = nil }
        } catch {
            guard requestedRevision > persistedRevision else { return }
            failedRevision = max(failedRevision, requestedRevision)
            persistenceError = String(localized: "Unsaved changes: \(error.localizedDescription)")
            throw error
        }
    }
}

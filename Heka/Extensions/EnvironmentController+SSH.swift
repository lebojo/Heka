import Foundation

extension EnvironmentController {
    func sshEnvironment(_ id: UUID) -> HekaEnvironment? {
        store.configuration.environment(id).flatMap { $0.isSSH ? $0 : nil }
    }

    @discardableResult
    func addSSH(name: String, symbol: SidebarSymbol? = nil, tint: SidebarTint? = nil, destination: String, port: Int? = nil) throws -> HekaEnvironment {
        let destination = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem = SSHDestination.problem(destination: destination, port: port) { throw WorkspaceError(message: problem.message) }
        let environment = HekaEnvironment(name: name.trimmingCharacters(in: .whitespacesAndNewlines), symbol: symbol, tint: tint,
                                          kind: .ssh(SSHSpec(destination: destination, port: port)))
        try store.add(environment)
        ssh.register(store.environments)
        store.states[environment.id] = .stopped
        do { try EnvironmentDisk.prepareHome(for: environment.id, in: applicationDirectory) } catch {
            _ = try? store.remove(environment.id)
            ssh.register(store.environments)
            throw error
        }
        return environment
    }

    func updateSSH(_ environment: HekaEnvironment) throws {
        guard let spec = environment.ssh else { throw EnvironmentLifecycleError.notContainer(environment.name) }
        if let problem = SSHDestination.problem(destination: spec.destination, port: spec.port) { throw WorkspaceError(message: problem.message) }
        let previous = store.configuration.environment(environment.id)?.ssh
        try store.update(environment)
        ssh.register(store.environments)
        guard previous?.destination != spec.destination || previous?.port != spec.port else { return }
        let transport = ssh.dropConnection(environment.id, reason: String(localized: "The address changed. Reconnect to use the new one."))
        Task { await ssh.closeControl(transport) }
    }

    func deleteSSH(_ id: UUID) async throws {
        guard !store.isReadOnly else {
            throw WorkspaceError(message: store.loadError ?? String(localized: "The environments can’t be changed because their file couldn’t be read."))
        }
        await ssh.forget(id)
        let root = EnvironmentDisk.root(for: id, in: applicationDirectory)
        if FileManager.default.fileExists(atPath: root.path) {
            do { try trashItem(root) } catch {
                throw EnvironmentLifecycleError.trashFailed(path: root.path, detail: error.localizedDescription)
            }
        }
        try store.remove(id)
        ssh.register(store.environments)
        environmentDeleted(id)
    }

    func sshDeletionReport(for id: UUID) async -> EnvironmentDeletionReport {
        var report = EnvironmentDeletionReport()
        guard let facts = ssh.status(of: id).facts else {
            report.remoteSessionsError = String(localized: "Heka isn’t connected to the host, so it can’t tell whether tmux sessions are left running there. Cancel and connect first to check.")
            return report
        }
        guard facts.hasTmux else { return report }
        do { report.remoteSessions = try await ssh.leftoverSessions(in: id) } catch { report.remoteSessionsError = error.localizedDescription }
        return report
    }
}

import Foundation

extension WorkspaceStore {
    func projects(inEnvironment id: UUID) -> [Project] {
        projects.filter { $0.environment == id }
    }

    func projects(inWorkspace id: UUID) -> [Project] {
        projects.filter { $0.workspace == id }
    }

    func openTerminalCount(inEnvironment id: UUID) -> Int {
        openTerminalCount(in: projects(inEnvironment: id))
    }

    func openTerminalCount(inWorkspace id: UUID) -> Int {
        openTerminalCount(in: projects(inWorkspace: id))
    }

    private func openTerminalCount(in projects: [Project]) -> Int {
        projects
            .flatMap(\.worktrees)
            .flatMap(\.terminals)
            .filter { sessions.isRunning($0.id) }
            .count
    }

    func ensureEnvironmentCanBeForgotten(_ id: UUID) throws {
        guard id != HekaEnvironment.mainID else { throw WorkspaceError(message: String(localized: "This Mac can’t be changed.")) }
        guard !projects(inEnvironment: id).contains(where: { busyProjects.contains($0.id) }) else {
            throw WorkspaceError(message: String(localized: "A Git operation is in progress in this environment. Try again when it’s finished."))
        }
    }

    func forgetEnvironment(_ id: UUID) throws {
        try ensureEnvironmentCanBeForgotten(id)
        for project in projects(inEnvironment: id) { removeProject(project.id) }
        forgetEnvironmentLayout(id)
    }

    func forgetDeletedEnvironment(_ id: UUID) {
        guard id != HekaEnvironment.mainID else { return }
        forgetProjects(Set(projects(inEnvironment: id).map(\.id)))
        forgetEnvironmentLayout(id)
    }
}

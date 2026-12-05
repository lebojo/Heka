import Foundation

extension WorkspaceStore {
    func projects(inEnvironment id: UUID) -> [Project] {
        projects.filter { $0.environment == id }
    }

    func openTerminalCount(inEnvironment id: UUID) -> Int {
        projects(inEnvironment: id)
            .flatMap(\.worktrees)
            .flatMap(\.terminals)
            .filter { sessions.isRunning($0.id) }
            .count
    }

    func forgetEnvironment(_ id: UUID) throws {
        guard id != HekaEnvironment.mainID else { throw WorkspaceError(message: String(localized: "This Mac can’t be changed.")) }
        let projects = projects(inEnvironment: id)
        guard !projects.contains(where: { busyProjects.contains($0.id) }) else {
            throw WorkspaceError(message: String(localized: "A Git operation is in progress in this environment. Try again when it’s finished."))
        }
        for project in projects { removeProject(project.id) }
    }
}

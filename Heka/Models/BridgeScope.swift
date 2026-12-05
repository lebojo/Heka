import Foundation

struct BridgeScope: Sendable {
    let environmentID: UUID
    let pathMap: EnvironmentPathMap

    static let host = BridgeScope(environmentID: HekaEnvironment.mainID, pathMap: .identity)

    var isHost: Bool { environmentID == HekaEnvironment.mainID }

    func contains(_ project: Project) -> Bool {
        project.environment == environmentID
    }

    func projects(in projects: [Project]) -> [Project] {
        projects.filter(contains)
    }

    func context(_ context: TerminalContext?) -> TerminalContext? {
        context.flatMap { $0.environmentID == environmentID ? $0 : nil }
    }

    func workspace(_ state: Workspace) -> Workspace {
        let projects = projects(in: state.projects)
        guard !isHost else {
            return Workspace(version: state.version, folders: state.folders, projects: projects, selection: state.selection.flatMap { id in
                projects.contains { $0.worktrees.contains { $0.terminals.contains { $0.id == id } } } ? id : nil
            }, collapsed: state.collapsed)
        }
        let used = Set(projects.compactMap(\.folderID))
        let kept = used.union(used.flatMap { state.folders.ancestors(of: $0) })
        return Workspace(version: state.version, folders: state.folders.filter { kept.contains($0.id) }, projects: projects)
    }

    func hostDirectory(forContainer directory: String?) -> String? {
        directory.flatMap(pathMap.hostPath(forContainer:))
    }

    func projectPath(_ path: String) throws -> String {
        guard !isHost else { return path }
        guard let home = pathMap.containerHomeHostPath, let host = pathMap.hostPath(forContainer: path) else { throw Self.outsideHome }
        let canonical = WorkspacePath.canonical(URL(fileURLWithPath: host))
        let canonicalHome = WorkspacePath.canonical(URL(fileURLWithPath: home))
        guard canonical == canonicalHome || canonical.hasPrefix(canonicalHome + "/") else { throw Self.outsideHome }
        return canonical
    }

    private static var outsideHome: WorkspaceError {
        WorkspaceError(message: String(localized: "This folder isn’t inside the environment’s home folder."))
    }
}

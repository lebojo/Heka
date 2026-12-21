import Foundation

struct BridgeScope: Sendable {
    let environmentID: UUID
    let pathMap: EnvironmentPathMap
    var isLocalWorkspace = false

    static let host = BridgeScope(environmentID: HekaEnvironment.mainID, pathMap: .identity)

    static func workspace(_ id: UUID) -> BridgeScope { BridgeScope(environmentID: id, pathMap: .identity, isLocalWorkspace: true) }

    var isHost: Bool { environmentID == HekaEnvironment.mainID || isLocalWorkspace }

    var browserRefusal: String? {
        isHost ? nil : String(localized: "The browser belongs to this Mac: agents in a container environment cannot use it.")
    }

    func contains(_ project: Project) -> Bool {
        isHost ? project.workspace == environmentID : project.environment == environmentID
    }

    func projects(in projects: [Project]) -> [Project] {
        projects.filter(contains)
    }

    func context(_ context: TerminalContext?) -> TerminalContext? {
        context.flatMap { (isHost ? $0.workspaceID : $0.environmentID) == environmentID ? $0 : nil }
    }

    func workspace(_ state: Workspace) -> Workspace {
        let projects = projects(in: state.projects)
        guard !isHost else {
            return Workspace(version: state.version, folders: state.folders(in: environmentID), projects: projects, selection: state.selection.flatMap { id in
                projects.contains { $0.worktrees.contains { $0.terminals.contains { $0.id == id } } } ? id : nil
            }, collapsed: state.collapsed)
        }
        let used = Set(projects.compactMap(\.folderID))
        let kept = used.union(used.flatMap { state.folders.ancestors(of: $0) })
        return Workspace(version: state.version, folders: state.folders.filter { kept.contains($0.id) }, projects: projects)
    }

    func presented(_ response: BridgeResponse) -> BridgeResponse {
        guard !isHost else { return response }
        var response = response
        response.path = response.path.map(containerPath)
        response.workspace = response.workspace.map(presented)
        return response
    }

    private func presented(_ workspace: Workspace) -> Workspace {
        var workspace = workspace
        workspace.folders = workspace.folders.map { folder in
            var folder = folder
            folder.sourcePath = folder.sourcePath.flatMap(pathMap.containerPath(forHost:))
            return folder
        }
        workspace.projects = workspace.projects.map { project in
            var project = project
            project.path = containerPath(project.path)
            project.worktrees = project.worktrees.map { worktree in
                var worktree = worktree
                worktree.path = containerPath(worktree.path)
                return worktree
            }
            return project
        }
        return workspace
    }

    private func containerPath(_ path: String) -> String {
        pathMap.containerPath(forHost: path) ?? path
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

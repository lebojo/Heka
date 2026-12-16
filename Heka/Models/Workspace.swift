import Foundation

struct ProjectFolder: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var sourcePath: String? = nil
    var parentID: UUID? = nil
    var symbol: SidebarSymbol? = nil
    var tint: SidebarTint? = nil
    var environmentID: UUID? = nil
    var workspaceID: UUID? = nil

    var appearance: SidebarAppearance { SidebarAppearance(kind: .folder, symbol: symbol, tint: tint) }

    var environment: UUID { environmentID ?? HekaEnvironment.mainID }

    var workspace: UUID { workspaceID ?? environment }
}

extension ProjectFolder {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        sourcePath = try container.decodeIfPresent(String.self, forKey: .sourcePath)
        parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
        symbol = try? container.decodeIfPresent(SidebarSymbol.self, forKey: .symbol)
        tint = try? container.decodeIfPresent(SidebarTint.self, forKey: .tint)
        environmentID = try container.decodeIfPresent(UUID.self, forKey: .environmentID)
        workspaceID = try? container.decodeIfPresent(UUID.self, forKey: .workspaceID)
    }
}

struct TerminalRecord: Identifiable, Codable, Equatable, Sendable {
    static let defaultName = "Terminal"

    var id = UUID()
    var name: String
    var hasCustomName = false
    var resume: AgentResume? = nil
}

extension TerminalRecord {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let automaticNames = [Self.defaultName] + ConversationAgent.allCases.map(\.title)
        hasCustomName = try container.decodeIfPresent(Bool.self, forKey: .hasCustomName) ?? !automaticNames.contains(name)
        resume = try? container.decodeIfPresent(AgentResume.self, forKey: .resume)
    }
}

struct WorktreeGroup: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
}

struct Worktree: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var path: String
    var isPrimary = false
    var terminals: [TerminalRecord] = []
    var groupID: UUID? = nil
    var layouts: [TerminalLayout] = []

    var displayName: String { isPrimary ? String(localized: "Main") : name }

    func layout(containing leafID: UUID) -> TerminalLayout? {
        layouts.first { $0.contains(leafID) }
    }

    func hasLeaf(_ id: UUID) -> Bool {
        terminals.contains { $0.id == id } || layout(containing: id) != nil
    }

    func layouts(moving id: UUID, beside target: UUID, edge: DropEdge) -> [TerminalLayout] {
        layouts(moving: layouts.lazy.compactMap { $0.leaf(id) }.first ?? .terminal(id), beside: target, edge: edge)
    }

    func layouts(moving leaf: TerminalLayout, beside target: UUID, edge: DropEdge) -> [TerminalLayout] {
        let targetLayout = layout(containing: target)
        let moved = (targetLayout ?? .terminal(target)).moving(leaf, beside: target, edge: edge)
        let placed = layouts.compactMap { $0.contains(target) ? moved : $0.removing(leaf.id) }
        return (targetLayout == nil ? placed + [moved] : placed).filter(\.isGroup)
    }

    func layouts(removing id: UUID) -> [TerminalLayout] {
        layouts.compactMap { $0.removing(id) }.filter(\.isGroup)
    }

    var withoutPanes: Worktree {
        var copy = self
        copy.layouts = layouts.compactMap(\.withoutPanes).filter(\.isSplit)
        return copy
    }
}

extension Worktree {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        path = try container.decode(String.self, forKey: .path)
        isPrimary = try container.decode(Bool.self, forKey: .isPrimary)
        terminals = try container.decode([TerminalRecord].self, forKey: .terminals)
        groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
        layouts = try container.decodeIfPresent([TerminalLayout].self, forKey: .layouts) ?? []
    }
}

struct Project: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var path: String
    var folderID: UUID?
    var worktrees: [Worktree]
    var symbol: SidebarSymbol? = nil
    var tint: SidebarTint? = nil
    var worktreeGroups: [WorktreeGroup] = []
    var environmentID: UUID? = nil
    var workspaceID: UUID? = nil

    var appearance: SidebarAppearance { SidebarAppearance(kind: .project, symbol: symbol, tint: tint) }

    var environment: UUID { environmentID ?? HekaEnvironment.mainID }

    var workspace: UUID { workspaceID ?? environment }

    func worktrees(in groupID: UUID?) -> [Worktree] {
        worktrees.filter { !$0.isPrimary && $0.groupID == groupID }
    }

    func hasWorktreeGroup(named name: String, excluding groupID: UUID? = nil) -> Bool {
        worktreeGroups.contains { $0.id != groupID && $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    struct OpenTerminal: Equatable {
        let worktreeID: UUID
        let terminalID: UUID
    }

    func openTerminal(preferring selected: UUID?, avoiding removing: Set<UUID>) -> OpenTerminal? {
        let usable = worktrees.filter { !removing.contains($0.id) }
        if let selected, let worktree = usable.first(where: { $0.terminals.contains { $0.id == selected } }) {
            return OpenTerminal(worktreeID: worktree.id, terminalID: selected)
        }
        guard let worktree = usable.first(where: { !$0.terminals.isEmpty }), let terminal = worktree.terminals.first else { return nil }
        return OpenTerminal(worktreeID: worktree.id, terminalID: terminal.id)
    }

    func worktreeForNewTerminal(avoiding removing: Set<UUID>) -> Worktree? {
        let usable = worktrees.filter { !removing.contains($0.id) }
        return usable.first(where: \.isPrimary) ?? usable.first
    }

    init(url: URL, folderID: UUID? = nil, terminals: [TerminalRecord] = [], environmentID: UUID? = nil, workspaceID: UUID? = nil) {
        let path = WorkspacePath.canonical(url)
        self.name = url.lastPathComponent
        self.path = path
        self.folderID = folderID
        self.worktrees = [Worktree(name: "Main", path: path, isPrimary: true, terminals: terminals)]
        self.environmentID = environmentID == HekaEnvironment.mainID ? nil : environmentID
        self.workspaceID = workspaceID == HekaEnvironment.mainID || workspaceID == environmentID ? nil : workspaceID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        path = try container.decode(String.self, forKey: .path)
        folderID = try container.decodeIfPresent(UUID.self, forKey: .folderID)
        worktrees = try container.decode([Worktree].self, forKey: .worktrees)
        symbol = try? container.decodeIfPresent(SidebarSymbol.self, forKey: .symbol)
        tint = try? container.decodeIfPresent(SidebarTint.self, forKey: .tint)
        worktreeGroups = try container.decodeIfPresent([WorktreeGroup].self, forKey: .worktreeGroups) ?? []
        environmentID = try container.decodeIfPresent(UUID.self, forKey: .environmentID)
        workspaceID = try? container.decodeIfPresent(UUID.self, forKey: .workspaceID)
    }
}

struct EnvironmentView: Codable, Equatable, Sendable {
    var selection: UUID? = nil
    var collapsed: Set<UUID> = []
}

extension EnvironmentView {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        selection = try? container.decodeIfPresent(UUID.self, forKey: .selection)
        collapsed = (try? container.decodeIfPresent(Set<UUID>.self, forKey: .collapsed)) ?? []
    }
}

struct Workspace: Codable, Equatable, Sendable {
    var version = 1
    var folders: [ProjectFolder] = []
    var projects: [Project] = []
    var selection: UUID?
    var collapsed: Set<UUID> = []
    var environmentViews: [UUID: EnvironmentView] = [:]
    var recentTerminals: [UUID] = []

    private enum CodingKeys: String, CodingKey {
        case version, folders, projects, selection, collapsed, environmentViews, recentTerminals
    }
}

extension Workspace {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        folders = try container.decodeIfPresent([ProjectFolder].self, forKey: .folders) ?? []
        projects = try container.decodeIfPresent([Project].self, forKey: .projects) ?? []
        selection = try? container.decodeIfPresent(UUID.self, forKey: .selection)
        collapsed = (try? container.decodeIfPresent(Set<UUID>.self, forKey: .collapsed)) ?? []
        environmentViews = ((try? container.decodeIfPresent([String: EnvironmentView].self, forKey: .environmentViews)) ?? [:]).keyedByUUID
        recentTerminals = Array(((try? container.decodeIfPresent([UUID].self, forKey: .recentTerminals)) ?? []).prefix(Self.recentTerminalLimit))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(folders, forKey: .folders)
        try container.encode(projects, forKey: .projects)
        try container.encodeIfPresent(selection, forKey: .selection)
        try container.encode(collapsed, forKey: .collapsed)
        if !environmentViews.isEmpty { try container.encode(environmentViews.keyedByUUIDString, forKey: .environmentViews) }
        if !recentTerminals.isEmpty { try container.encode(recentTerminals, forKey: .recentTerminals) }
    }

    static let recentTerminalLimit = 20

    static func recentTerminals(_ recent: [UUID], using terminalID: UUID) -> [UUID] {
        Array(([terminalID] + recent.filter { $0 != terminalID }).prefix(recentTerminalLimit))
    }

    func projects(in workspaceID: UUID) -> [Project] {
        projects.filter { $0.workspace == workspaceID }
    }

    func folders(in workspaceID: UUID) -> [ProjectFolder] {
        folders.filter { $0.workspace == workspaceID }
    }
}

extension Workspace {
    var withoutPanes: Workspace {
        var copy = self
        for project in copy.projects.indices {
            copy.projects[project].worktrees = copy.projects[project].worktrees.map(\.withoutPanes)
        }
        return copy
    }
}

extension Workspace {
    func location(containing directory: String) -> (projectID: UUID, worktreeID: UUID)? {
        let matches = projects.flatMap { project in
            project.worktrees.filter { directory == $0.path || directory.hasPrefix($0.path + "/") }.map { (project, $0) }
        }
        guard let (project, worktree) = matches.max(by: { $0.1.path.count < $1.1.path.count }) else { return nil }
        return (project.id, worktree.id)
    }
}

struct FolderDestination: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
}

extension [ProjectFolder] {
    func canMove(_ id: UUID, to parentID: UUID?) -> Bool {
        guard let folder = first(where: { $0.id == id }), folder.parentID != parentID else { return false }
        guard let parentID else { return true }
        return contains { $0.id == parentID } && !subtree(of: id).contains(parentID)
    }

    func isRoot(_ folder: ProjectFolder) -> Bool {
        guard let parentID = folder.parentID else { return true }
        return !contains { $0.id == parentID }
    }

    func children(of parentID: UUID?) -> [ProjectFolder] {
        guard let parentID else { return filter(isRoot) }
        return filter { $0.parentID == parentID }
    }

    func ancestors(of id: UUID) -> [UUID] {
        var result: [UUID] = []
        var current = first { $0.id == id }?.parentID
        while let parentID = current, !result.contains(parentID), let parent = first(where: { $0.id == parentID }) {
            result.append(parentID)
            current = parent.parentID
        }
        return result
    }

    func subtree(of id: UUID) -> Set<UUID> {
        var result: Set<UUID> = [id]
        var pending = [id]
        while let parentID = pending.popLast() {
            for child in children(of: parentID) where result.insert(child.id).inserted {
                pending.append(child.id)
            }
        }
        return result
    }

    func destinations(excluding excludedID: UUID? = nil, in workspaceID: UUID = HekaEnvironment.mainID) -> [FolderDestination] {
        let scoped = filter { $0.workspace == workspaceID }
        let excluded = excludedID.map(scoped.subtree) ?? []
        func walk(_ parentID: UUID?, prefix: String) -> [FolderDestination] {
            scoped.children(of: parentID).filter { !excluded.contains($0.id) }.flatMap { folder in
                let title = prefix + folder.name
                return [FolderDestination(id: folder.id, title: title)] + walk(folder.id, prefix: title + " › ")
            }
        }
        return walk(nil, prefix: "")
    }
}

struct TerminalContext: Equatable, Sendable {
    struct ProjectInfo: Equatable, Sendable {
        let id: UUID
        let name: String
    }

    struct WorktreeInfo: Equatable, Sendable {
        let id: UUID
        let name: String
        let path: String
        let isPrimary: Bool
    }

    let project: ProjectInfo
    let worktree: WorktreeInfo
    let terminal: TerminalRecord
    let environmentID: UUID
    let workspaceID: UUID

    var isInMainEnvironment: Bool { environmentID == HekaEnvironment.mainID }

    init(project: Project, worktree: Worktree, terminal: TerminalRecord) {
        self.project = ProjectInfo(id: project.id, name: project.name)
        self.worktree = WorktreeInfo(id: worktree.id, name: worktree.displayName, path: worktree.path, isPrimary: worktree.isPrimary)
        self.terminal = terminal
        environmentID = project.environment
        workspaceID = project.workspace
    }

    init?(terminalID: UUID?, in projects: [Project]) {
        for project in projects {
            for worktree in project.worktrees {
                if let terminal = worktree.terminals.first(where: { $0.id == terminalID }) {
                    self.init(project: project, worktree: worktree, terminal: terminal)
                    return
                }
            }
        }
        return nil
    }
}

struct WorkspaceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum WorkspacePath {
    static func canonical(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.standardizedFileURL.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    static func isFolder(_ url: URL) -> Bool {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
        return values.isDirectory == true && values.isPackage != true
    }
}

extension Workspace {
    func worktreeGroup(_ reference: String, in project: Project?) throws -> (project: Project, group: WorktreeGroup)? {
        if let id = UUID(uuidString: reference) {
            for candidate in projects {
                if let group = candidate.worktreeGroups.first(where: { $0.id == id }) { return (candidate, group) }
            }
            throw WorkspaceError(message: String(localized: "Worktree group not found. Get its UUID with heka list."))
        }
        return try worktreeGroup(named: reference, in: project)
    }

    func worktreeGroup(named reference: String, in project: Project?) throws -> (project: Project, group: WorktreeGroup)? {
        let name = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw WorkspaceError(message: String(localized: "The group name can’t be empty.")) }
        guard let project else {
            throw WorkspaceError(message: String(localized: "Project not found. Pass the group’s UUID, or run the command from a Heka terminal or from the folder of a project open in Heka."))
        }
        return project.worktreeGroups.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }.map { (project, $0) }
    }
}

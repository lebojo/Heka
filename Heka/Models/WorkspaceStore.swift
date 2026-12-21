import AppKit
import Observation

struct PendingReveal {
    let workspace: UUID
    let target: JumpTarget
    let revealingOnly: Bool
    var requestedAt = Date.now
    static let lifetime: TimeInterval = 5
}

struct ForgottenWorktree: Sendable {
    let worktree: Worktree
    let index: Int
    let selection: UUID?
}

@MainActor @Observable final class WorkspaceStore {
    private(set) var folders: [ProjectFolder] = []
    private(set) var projects: [Project] = [] {
        didSet {
            refreshWindows()
            updateTerminalBlocks(previous: oldValue)
            if !WorkInProgress.listsSameTerminals(oldValue, projects) { updateWorkInProgress() }
            pruneCoordination()
        }
    }
    var collapsed: Set<UUID> = []
    var environmentViews: [UUID: EnvironmentView] = [:]
    var activeWorkspaceID = HekaEnvironment.mainID
    var windows: [WindowState] = []
    var activeWindow: WindowState!
    var displayOwnership = DisplayOwnership()
    @ObservationIgnored private(set) var fallbackWindowState: WindowState!
    var selection: UUID? {
        get { activeWindow.selection.id }
        set { activeWindow.selection.id = newValue }
    }
    @ObservationIgnored private(set) var recentTerminals: [UUID] = []
    var selectedContext: TerminalContext? { activeWindow.selectedContext }
    var selectedSubagent: SubagentSelection? { activeWindow.selectedSubagent }
    var persistedSelection: UUID? { activeWindow.persistedSelection }
    var state: Workspace {
        var views = environmentViews
        var mainView = EnvironmentView(selection: persistedSelection, collapsed: collapsed)
        if activeWorkspaceID != HekaEnvironment.mainID {
            mainView = views[HekaEnvironment.mainID] ?? EnvironmentView()
            views[activeWorkspaceID] = EnvironmentView(selection: persistedSelection, collapsed: collapsed)
        }
        views[HekaEnvironment.mainID] = nil
        return Workspace(folders: folders, projects: projects, selection: mainView.selection, collapsed: mainView.collapsed,
                         environmentViews: views, recentTerminals: recentTerminals)
    }
    private(set) var persistenceError: String?
    private(set) var hasUnsavedChanges = false
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var persistedRevision: UInt64 = 0
    @ObservationIgnored private var failedRevision: UInt64 = 0
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private(set) var restoring = false
    @ObservationIgnored var staleRepairPending = false
    private var removingWorktrees: Set<UUID> = []
    @ObservationIgnored private var terminalsBeingForgotten: Set<UUID> = []
    @ObservationIgnored private var recentResumes: [String: (terminal: UUID, at: ContinuousClock.Instant)] = [:]
    @ObservationIgnored private var restoredSessions = false
    @ObservationIgnored private(set) var isTerminating = false
    @ObservationIgnored private(set) var draggedTerminal: UUID?
    @ObservationIgnored private(set) var draggedProject: UUID?
    private var draggedTerminalWorktree: UUID?
    private var isDraggingPane = false
    @ObservationIgnored private var draggedPane: (pane: LayoutPane, worktreeID: UUID)?
    var focusedPane: UUID? {
        get { activeWindow.focusedPane }
        set { activeWindow.focusedPane = newValue }
    }
    @ObservationIgnored private var dragExpiry: Task<Void, Never>?
    var discardRequest: DiscardRequest?
    let paneEdits = PaneEditBuffers()
    var focusedLayoutPane: UUID? { activeWindow.focusedLayoutPane }
    private let writer: WorkspaceWriter
    var errorMessage: String?
    var unmergedRemoval: UnmergedRemoval?
    var busyProjects: Set<UUID> = []
    private(set) var orphanWorktrees: [DiscoveredWorktree] = []
    @ObservationIgnored private(set) var orphanOwners: [String: UUID?] = [:]
    private(set) var workInProgress: [WorkInProgressGroup] = []
    private(set) var workInProgressRows: [WorkInProgressRow] = []
    private var terminalBlocksByWorktree: [UUID: [SidebarTerminalBlock]] = [:]
    @ObservationIgnored private var orphanScan: UInt64 = 0
    private(set) var isImporting = false
    var canImport: Bool { !isReadOnly && !isImporting }
    var pendingImport: RepositoryImport?
    @ObservationIgnored private var queuedImports: [RepositoryImport] = []
    let sessions = TerminalSessions()
    let coordination: CoordinationStore
    private let fileURL: URL
    let applicationDirectory: URL
    let routing: EnvironmentRouting
    @ObservationIgnored var environmentName: @MainActor (UUID) -> String? = { _ in nil }
    @ObservationIgnored var workspaceName: @MainActor (UUID) -> String? = { _ in nil }
    @ObservationIgnored var executionEnvironment: @MainActor (UUID) -> UUID = { $0 }
    @ObservationIgnored var agentsObserved: @MainActor () -> Void = {}
    @ObservationIgnored var showWorkspace: (@MainActor (UUID) -> Void)?
    @ObservationIgnored private var pendingReveal: PendingReveal?
    private var canSave = true

    init(fileURL: URL = WorkspaceDisk.applicationDirectory.appendingPathComponent("workspace.json"),
         applicationDirectory: URL = WorkspaceDisk.applicationDirectory, routing: EnvironmentRouting = .shared) {
        self.fileURL = fileURL
        self.applicationDirectory = applicationDirectory
        self.routing = routing
        writer = WorkspaceWriter(fileURL: fileURL)
        coordination = CoordinationStore(directory: fileURL.deletingLastPathComponent())
        let fallback = WindowState(store: self)
        fallbackWindowState = fallback
        activeWindow = fallback
        do { restore(try WorkspaceDisk.load(from: fileURL)) }
        catch {
            canSave = false
            errorMessage = String(localized: "Couldn’t read the organization. The original file was preserved: \(fileURL.path)\n\(error.localizedDescription)")
        }
        if errorMessage == nil { errorMessage = coordination.loadNotice }
        sessions.delegate = self
    }

    var isReadOnly: Bool { !canSave }

    func retryLoading() {
        guard isReadOnly else { return }
        do {
            restore(try WorkspaceDisk.load(from: fileURL))
            canSave = true
            errorMessage = nil
            restoreSessions()
        } catch { errorMessage = String(localized: "The organization is still unreadable. The original file is kept: \(fileURL.path)\n\(error.localizedDescription)") }
    }

    var terminalCount: Int { visibleProjects.reduce(0) { $0 + $1.worktrees.reduce(0) { $0 + $1.terminals.count } } }

    func updateWorkInProgress() {
        let groups = WorkInProgress.groups(in: visibleProjects, statuses: sessions.agentStatuses, agents: sessions.runningAgents)
        guard workInProgress != groups else { return }
        workInProgress = groups
        workInProgressRows = groups.flatMap(\.rows)
    }

    private func updateTerminalBlocks(previous: [Project]) {
        let previousWorktrees = Dictionary(previous.flatMap(\.worktrees).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let blocks = projects.flatMap(\.worktrees).reduce(into: [UUID: [SidebarTerminalBlock]]()) { blocks, worktree in
            guard blocks[worktree.id] == nil else { return }
            let old = previousWorktrees[worktree.id]
            if let cached = terminalBlocksByWorktree[worktree.id], old?.terminals == worktree.terminals, old?.layouts == worktree.layouts {
                blocks[worktree.id] = cached
            } else {
                blocks[worktree.id] = worktree.terminalBlocks(showing: worktree.terminals)
            }
        }
        if blocks != terminalBlocksByWorktree { terminalBlocksByWorktree = blocks }
    }

    private func refreshSelectedSubagent() {
        everyWindow.forEach { $0.refreshSubagent() }
    }

    func leaveSubagent() {
        activeWindow.leaveSubagent()
    }

    func context(for terminalID: UUID?) -> TerminalContext? {
        TerminalContext(terminalID: terminalID, in: projects)
    }

    func startableContext(for terminalID: UUID) -> TerminalContext? {
        context(for: terminalID).flatMap { removingWorktrees.contains($0.worktree.id) ? nil : $0 }
    }

    func startSession(for terminalID: UUID) {
        guard let context = startableContext(for: terminalID) else { return }
        sessions.start(context)
    }

    subscript(expanded id: UUID) -> Bool {
        get { isExpanded(id) }
        set { setExpanded(id, newValue) }
    }

    func isExpanded(_ id: UUID) -> Bool { !collapsed.contains(id) }
    func setExpanded(_ id: UUID, _ expanded: Bool) {
        if expanded { collapsed.remove(id) } else { collapsed.insert(id) }
        save()
    }

    func revealSelectedTerminal() {
        guard let terminalID = selectedContext?.terminal.id else { return }
        let ancestors = SidebarReveal.collapsedAncestors(of: terminalID, in: projects, folders: folders)
        if !collapsed.isDisjoint(with: ancestors) {
            collapsed.subtract(ancestors)
            save()
        }
        let blocks = selectedContext.flatMap { terminalBlocksByWorktree[$0.worktree.id] } ?? []
        activeWindow.selection.revealRequest = SidebarReveal(blockID: blocks.first { $0.contains(terminalID) }?.id ?? terminalID)
    }

    var displayedTerminals: Set<UUID> {
        guard let context = selectedContext else { return [] }
        let block = terminalBlocksByWorktree[context.worktree.id]?.first { $0.contains(context.terminal.id) }
        return Set(block?.terminalIDs ?? [context.terminal.id])
    }

    func existingFolderID(_ id: UUID?) -> UUID? {
        id.flatMap { id in folders.contains { $0.id == id } ? id : nil }
    }

    @discardableResult func addFolder(_ name: String, parentID: UUID? = nil, in environmentID: UUID? = nil) -> UUID {
        let environmentID = environmentID ?? activeWorkspaceID
        let parentID = folderID(parentID, in: environmentID)
        let execution = executionID(of: environmentID)
        let folder = ProjectFolder(name: name.trimmingCharacters(in: .whitespacesAndNewlines), parentID: parentID,
                                   environmentID: execution == HekaEnvironment.mainID ? nil : execution,
                                   workspaceID: environmentID == execution || environmentID == HekaEnvironment.mainID ? nil : environmentID)
        folders.append(folder)
        if let parentID { revealFolder(parentID) }
        save()
        return folder.id
    }

    func canMoveFolder(_ id: UUID, to parentID: UUID?) -> Bool {
        folders.canMove(id, to: parentID) && sameEnvironment(folderID: id, parentID: parentID)
    }

    func moveFolder(_ id: UUID, to parentID: UUID?) {
        guard canMoveFolder(id, to: parentID), let index = folders.firstIndex(where: { $0.id == id }) else { return }
        var folder = folders[index]
        folder.parentID = parentID
        folders = folders.removingAndAppending(at: index, folder)
        if let parentID { revealFolder(parentID) }
        save()
    }

    func drop(_ items: [SidebarDropItem], into folderID: UUID) -> Bool {
        let folderURLs = items.compactMap(\.folderURL)
        if !folderURLs.isEmpty { return acceptDroppedFolders(folderURLs, into: folderID) }
        guard let id = items.first?.sidebarItemID else { return false }
        return drop(id, into: folderID)
    }

    func drop(_ id: UUID, into folderID: UUID) -> Bool {
        if projects.contains(where: { $0.id == id }) {
            moveProject(id, to: folderID)
            return true
        }
        guard canMoveFolder(id, to: folderID) else { return false }
        moveFolder(id, to: folderID)
        return true
    }

    func appearance(of id: UUID) -> SidebarAppearance? {
        folders.first { $0.id == id }?.appearance ?? projects.first { $0.id == id }?.appearance
    }

    func setAppearance(_ appearance: SidebarAppearance, for id: UUID) {
        if let index = folders.firstIndex(where: { $0.id == id }) {
            folders[index].symbol = appearance.symbol
            folders[index].tint = appearance.tint
        } else if let index = projects.firstIndex(where: { $0.id == id }) {
            projects[index].symbol = appearance.symbol
            projects[index].tint = appearance.tint
        } else { return }
        save()
    }

    @discardableResult func addProject(_ url: URL, folderID: UUID? = nil, environmentID: UUID? = nil) throws -> Project {
        let canonical = URL(fileURLWithPath: WorkspacePath.canonical(url))
        let expected = environmentID ?? activeWorkspaceID
        let environmentID = try requireEnvironment(expected, containing: canonical.path)
        let folderID = self.folderID(folderID, in: expected)
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &directory), directory.boolValue else {
            throw WorkspaceError(message: String(localized: "This folder is no longer accessible: \(canonical.path)"))
        }
        if let index = projects.firstIndex(where: { $0.path == canonical.path }) {
            guard projects[index].workspace == expected else {
                let name = workspaceName(projects[index].workspace) ?? String(localized: "another workspace")
                throw WorkspaceError(message: String(localized: "“\(projects[index].name)” is already in the workspace “\(name)”. Move it from its context menu with Move to Workspace."))
            }
            if let folderID { projects[index].folderID = folderID }
            save()
            return projects[index]
        }
        let project = Project(url: canonical, folderID: folderID, environmentID: environmentID, workspaceID: expected)
        projects.append(project)
        save()
        Task(priority: .utility) { await refreshWorktrees(project.id) }
        return project
    }

    func chooseProjects(in folderID: UUID? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = activeEnvironmentHome
        panel.prompt = String(localized: "Add")
        panel.message = String(localized: "Choose a Git repository or a folder containing several repositories. They’ll be grouped automatically.")
        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor in
                do { for url in panel.urls { try await self?.addLocation(url, folderID: folderID) } }
                catch { self?.errorMessage = error.localizedDescription }
            }
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = activeEnvironmentHome
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "The Git repositories in this folder will be added as projects under a virtual folder. The files stay where they are.")
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in await self?.importFolder(url) }
        }
    }

    func addLocation(_ url: URL, folderID: UUID? = nil, review: Bool = true) async throws {
        guard let plan = try await planImport(of: url, into: folderID) else { return }
        if plan.repositoryPaths.isEmpty || plan.repositoryPaths == [WorkspacePath.canonical(url)] {
            _ = try addProject(url, folderID: folderID)
        } else {
            await submit(plan, review: review)
        }
    }

    func importFolder(_ url: URL, into folderID: UUID? = nil, review: Bool = true) async {
        do {
            guard let plan = try await planImport(of: url, into: folderID) else { return }
            try await submitFolder(plan, review: review)
        } catch { errorMessage = error.localizedDescription }
    }

    func acceptDroppedFolders(_ urls: [URL], into folderID: UUID? = nil) -> Bool {
        let folders = urls.filter(WorkspacePath.isFolder)
        guard canImport, !folders.isEmpty else { return false }
        Task { await importDroppedFolders(folders, into: folderID) }
        return true
    }

    func importDroppedFolders(_ urls: [URL], into folderID: UUID? = nil, review: Bool = true) async {
        var failures: [String] = []
        for url in urls.filter(WorkspacePath.isFolder) {
            do {
                guard let plan = try await planImport(of: url, into: folderID) else { continue }
                if plan.repositoryPaths == [WorkspacePath.canonical(url)] {
                    try addProject(url, folderID: folderID)
                } else {
                    try await submitFolder(plan, review: review)
                }
            } catch { failures.append(error.localizedDescription) }
        }
        if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
    }

    func showNextImport() {
        guard pendingImport == nil, !queuedImports.isEmpty else { return }
        pendingImport = queuedImports.removeFirst()
    }

    func importRepositories(_ plan: RepositoryImport, keeping paths: Set<String>, flattened: Bool) async {
        guard !isReadOnly, !isImporting, let tree = plan.tree.keeping(paths) else { return }
        isImporting = true
        defer { isImporting = false }
        let filledFolders = Set(folders.map(\.id).filter { !isEmptyFolder($0) })
        let rootID = importRootFolder(for: plan)
        var addedIDs: [UUID] = []
        if flattened {
            for path in tree.repositoryPaths { placeRepository(path, in: rootID, added: &addedIDs) }
        } else {
            place(tree.children ?? [tree], in: rootID, added: &addedIDs)
        }
        removeEmptiedImportFolders(filledFolders)
        revealFolder(rootID)
        if selection == nil {
            let imported = Set(tree.repositoryPaths)
            selection = projects.first(where: { imported.contains($0.path) })?.worktrees.first?.terminals.first?.id
        }
        save()
        for id in addedIDs { await refreshWorktrees(id) }
    }

    private func planImport(of url: URL, into folderID: UUID?) async throws -> RepositoryImport? {
        guard !isReadOnly else { return nil }
        try requireActiveEnvironment(containing: WorkspacePath.canonical(url))
        guard !isImporting else { throw WorkspaceError(message: String(localized: "An import is already in progress.")) }
        isImporting = true
        defer { isImporting = false }
        let discovery = try await RepositoryDiscovery.scan(in: url)
        if discovery.repositories.isEmpty, let warning = discovery.warning {
            throw WorkspaceError(message: warning)
        }
        return RepositoryImport(source: url, discovery: discovery, target: folders.first { $0.id == folderID })
    }

    private func submitFolder(_ plan: RepositoryImport, review: Bool) async throws {
        guard !plan.repositoryPaths.isEmpty else {
            throw WorkspaceError(message: plan.warning ?? String(localized: "No Git repository found in this folder. Choose the folder that contains your repositories, or use Add Project for a folder without Git."))
        }
        await submit(plan, review: review)
    }

    private func submit(_ plan: RepositoryImport, review: Bool) async {
        guard review, plan.needsReview else {
            await importRepositories(plan, keeping: Set(plan.repositoryPaths), flattened: false)
            if let warning = plan.warning {
                errorMessage = String(localized: "The accessible repositories were added.") + "\n\n" + warning
            }
            return
        }
        queuedImports.append(plan)
        showNextImport()
    }

    private func importRootFolder(for plan: RepositoryImport) -> UUID {
        if let target = plan.targetFolderID, folders.contains(where: { $0.id == target }) { return target }
        if let folder = folders.first(where: { $0.sourcePath == plan.tree.path && $0.workspace == activeWorkspaceID }) { return folder.id }
        let folder = ProjectFolder(name: plan.destinationName, sourcePath: plan.tree.path, environmentID: stampedEnvironmentID, workspaceID: stampedWorkspaceID)
        folders.append(folder)
        return folder.id
    }

    private func importedFolder(named name: String, path: String, parentID: UUID) -> UUID {
        guard let index = folders.firstIndex(where: { $0.sourcePath == path && $0.workspace == activeWorkspaceID }) else {
            let folder = ProjectFolder(name: name, sourcePath: path, parentID: parentID, environmentID: stampedEnvironmentID, workspaceID: stampedWorkspaceID)
            folders.append(folder)
            return folder.id
        }
        let id = folders[index].id
        if canMoveFolder(id, to: parentID) { folders[index].parentID = parentID }
        return id
    }

    private func isEmptyFolder(_ id: UUID) -> Bool {
        !projects.contains { $0.folderID == id } && !folders.contains { $0.parentID == id }
    }

    private func removeEmptiedImportFolders(_ filledFolders: Set<UUID>) {
        while let emptied = folders.first(where: { $0.sourcePath != nil && filledFolders.contains($0.id) && isEmptyFolder($0.id) }) {
            folders.removeAll { $0.id == emptied.id }
            collapsed.remove(emptied.id)
        }
    }

    private func place(_ items: [RepositoryImportItem], in folderID: UUID, added: inout [UUID]) {
        for item in items {
            switch item {
            case .repository(let path, _):
                placeRepository(path, in: folderID, added: &added)
            case .folder(let path, let name, let children):
                let subfolderID = importedFolder(named: name, path: path, parentID: folderID)
                place(children, in: subfolderID, added: &added)
            }
        }
    }

    private func placeRepository(_ path: String, in folderID: UUID, added: inout [UUID]) {
        guard environmentID(forPath: path) == activeExecutionID else { return }
        if let index = projects.firstIndex(where: { $0.path == path }) {
            if projects[index].workspace == activeWorkspaceID { projects[index].folderID = folderID }
        } else {
            let project = Project(url: URL(fileURLWithPath: path), folderID: folderID, environmentID: stampedEnvironmentID, workspaceID: stampedWorkspaceID)
            projects.append(project)
            added.append(project.id)
        }
    }

    func moveProject(_ id: UUID, to folderID: UUID?) {
        guard existingFolderID(folderID) == folderID,
              let index = projects.firstIndex(where: { $0.id == id }), projects[index].folderID != folderID,
              folderID.map({ folderID in folders.first { $0.id == folderID }?.workspace == projects[index].workspace }) ?? true else { return }
        var project = projects[index]
        project.folderID = folderID
        projects = projects.removingAndAppending(at: index, project)
        if let folderID { revealFolder(folderID) }
        save()
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if let index = folders.firstIndex(where: { $0.id == id }) { folders[index].name = name }
        for p in projects.indices {
            if projects[p].id == id { projects[p].name = name }
            if let g = projects[p].worktreeGroups.firstIndex(where: { $0.id == id }),
               !projects[p].hasWorktreeGroup(named: name, excluding: id) { projects[p].worktreeGroups[g].name = name }
            for w in projects[p].worktrees.indices {
                for t in projects[p].worktrees[w].terminals.indices where projects[p].worktrees[w].terminals[t].id == id {
                    projects[p].worktrees[w].terminals[t].name = name
                    projects[p].worktrees[w].terminals[t].hasCustomName = true
                }
            }
        }
        save()
    }

    func applyConversationTitles(_ titles: [UUID: String]) {
        let changed = updateTerminals { terminal in
            guard !terminal.hasCustomName, let title = titles[terminal.id], terminal.name != title else { return false }
            terminal.name = title
            return true
        }
        if changed { save() }
    }

    func beginTermination() {
        recordAgentSessions()
        isTerminating = true
    }

    func cancelTermination() {
        isTerminating = false
    }

    func recordAgentSessions() {
        guard !isTerminating else { return }
        refreshSelectedSubagent()
        applyAgentResumes(sessions.agentResumes())
    }

    func applyAgentResumes(_ resumes: [UUID: AgentResume?]) {
        guard !resumes.isEmpty else { return }
        let changed = updateTerminals { terminal in
            guard let resume = resumes[terminal.id], terminal.resume != resume else { return false }
            terminal.resume = resume
            return true
        }
        if changed { save() }
    }

    func restoreSessions() {
        guard !restoredSessions, !isReadOnly else { return }
        restoredSessions = true
        for project in projects {
            for worktree in project.worktrees {
                for terminal in worktree.terminals where terminal.resume != nil {
                    sessions.start(TerminalContext(project: project, worktree: worktree, terminal: terminal))
                }
            }
        }
    }

    func useAutomaticName(_ terminalID: UUID) {
        updateTerminals { terminal in
            guard terminal.id == terminalID else { return false }
            terminal.hasCustomName = false
            terminal.name = TerminalRecord.defaultName
            return true
        }
        save()
    }

    func removeFolder(_ id: UUID) {
        guard let removed = folders.first(where: { $0.id == id }) else { return }
        let parentID = removed.parentID.flatMap { parent in folders.contains { $0.id == parent } ? parent : nil }
        folders.removeAll { $0.id == id }
        for index in folders.indices where folders[index].parentID == id { folders[index].parentID = parentID }
        projects = projects.map { project in
            var project = project
            if project.folderID == id { project.folderID = parentID }
            return project
        }
        collapsed.remove(id)
        save()
    }

    func removeProject(_ id: UUID) {
        guard !busyProjects.contains(id), let project = projects.first(where: { $0.id == id }) else { return }
        for terminal in project.worktrees.flatMap(\.terminals) { sessions.close(terminal.id) }
        projects.removeAll { $0.id == id }
        repairSelection()
        save()
    }

    func forgetProjects(_ ids: Set<UUID>) {
        let forgotten = projects.filter { ids.contains($0.id) }
        guard !forgotten.isEmpty else { return }
        for terminal in forgotten.flatMap(\.worktrees).flatMap(\.terminals) { sessions.close(terminal.id) }
        projects.removeAll { ids.contains($0.id) }
        repairSelection()
        save()
    }

    func forgetEnvironmentLayout(_ id: UUID) {
        guard id != HekaEnvironment.mainID else { return }
        let folderIDs = Set(folders.filter { $0.environment == id }.map(\.id))
        guard !folderIDs.isEmpty else { return }
        folders.removeAll { folderIDs.contains($0.id) }
        collapsed.subtract(folderIDs)
        save()
    }

    func beginDraggingProject(_ id: UUID) -> String {
        if draggedProject != id { draggedProject = id }
        return id.uuidString
    }

    func canMoveProject(_ id: UUID?, to target: HekaWorkspace) -> Bool {
        guard let project = projects.first(where: { $0.id == id }) else { return false }
        return project.environment == target.environmentID && project.workspace != target.id
    }

    func canMoveDraggedProject(to target: HekaWorkspace) -> Bool {
        canMoveProject(draggedProject, to: target)
    }

    func dropProject(_ items: [SidebarDropItem], onto target: HekaWorkspace) -> Bool {
        draggedProject = nil
        guard let id = items.first?.sidebarItemID, canMoveProject(id, to: target) else { return false }
        do { try moveProject(id, toWorkspace: target) }
        catch {
            errorMessage = error.localizedDescription
            return false
        }
        return true
    }

    func moveProject(_ id: UUID, toWorkspace target: HekaWorkspace) throws {
        guard let index = projects.firstIndex(where: { $0.id == id }) else {
            throw WorkspaceError(message: String(localized: "This project no longer exists."))
        }
        guard target.environmentID == projects[index].environment else {
            throw WorkspaceError(message: String(localized: "A project can only move to a workspace of its own environment."))
        }
        guard !busyProjects.contains(id) else {
            throw WorkspaceError(message: String(localized: "A Git operation is in progress in this project. Try again when it’s finished."))
        }
        guard projects[index].workspace != target.id else { return }
        var project = projects[index]
        project.workspaceID = target.isDefault ? nil : target.id
        project.folderID = nil
        projects = projects.removingAndAppending(at: index, project)
        repairSelection()
        updateWorkInProgress()
        save()
    }

    func convertFolder(_ folder: ProjectFolder, into workspace: HekaWorkspace) -> FolderConversion? {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return nil }
        let subtree = folders.subtree(of: folder.id)
        let moved = projects.filter { $0.folderID.map(subtree.contains) == true }
        let conversion = FolderConversion(
            workspace: workspace, folder: folder, folderIndex: index,
            descendants: folders.filter { subtree.contains($0.id) && $0.id != folder.id },
            placements: moved.map { .init(projectID: $0.id, folderID: $0.folderID, workspaceID: $0.workspaceID) },
            previousWorkspaceID: activeWorkspaceID, wasCollapsed: collapsed.contains(folder.id))
        let movedTerminals = Set(moved.flatMap(\.worktrees).flatMap(\.terminals).map(\.id))
        environmentViews[workspace.id] = EnvironmentView(selection: persistedSelection.flatMap { movedTerminals.contains($0) ? $0 : nil },
                                                         collapsed: collapsed.intersection(subtree).subtracting([folder.id]))
        folders.removeAll { $0.id == folder.id }
        for index in folders.indices where subtree.contains(folders[index].id) {
            folders[index].workspaceID = workspace.id
            if folders[index].parentID == folder.id { folders[index].parentID = nil }
        }
        let movedIDs = Set(moved.map(\.id))
        for index in projects.indices where movedIDs.contains(projects[index].id) {
            projects[index].workspaceID = workspace.id
            if projects[index].folderID == folder.id { projects[index].folderID = nil }
        }
        collapsed.subtract(subtree)
        updateWorkInProgress()
        save()
        return conversion
    }

    func revertFolderConversion(_ conversion: FolderConversion) {
        for original in conversion.descendants {
            if let index = folders.firstIndex(where: { $0.id == original.id }) { folders[index] = original }
        }
        folders.insert(conversion.folder, at: min(conversion.folderIndex, folders.count))
        for placement in conversion.placements {
            guard let index = projects.firstIndex(where: { $0.id == placement.projectID }) else { continue }
            projects[index].folderID = existingFolderID(placement.folderID)
            projects[index].workspaceID = placement.workspaceID
        }
        for index in folders.indices where folders[index].workspaceID == conversion.workspace.id { folders[index].workspaceID = conversion.folder.workspaceID }
        for index in projects.indices where projects[index].workspaceID == conversion.workspace.id { projects[index].workspaceID = conversion.folder.workspaceID }
        if conversion.wasCollapsed { collapsed.insert(conversion.folder.id) }
        dissolveWorkspace(conversion.workspace.id)
    }

    func dissolveWorkspace(_ id: UUID) {
        guard id != HekaEnvironment.mainID else { return }
        for index in projects.indices where projects[index].workspaceID == id {
            projects[index].workspaceID = nil
        }
        for index in folders.indices where folders[index].workspaceID == id { folders[index].workspaceID = nil }
        environmentViews[id] = nil
        updateWorkInProgress()
        save()
    }

    func releaseUnknownWorkspaces(known: Set<UUID>) {
        var changed = false
        for index in projects.indices {
            guard let id = projects[index].workspaceID, !known.contains(id) else { continue }
            projects[index].workspaceID = nil
            changed = true
        }
        for index in folders.indices {
            guard let id = folders[index].workspaceID, !known.contains(id) else { continue }
            folders[index].workspaceID = nil
            changed = true
        }
        for id in environmentViews.keys where id != HekaEnvironment.mainID && !known.contains(id) {
            environmentViews[id] = nil
            changed = true
        }
        if changed {
            updateWorkInProgress()
            save()
        }
    }

    func deletableBranch(for removal: Removal) async -> String? {
        guard case .worktree(let projectID, let worktreeID, _) = removal,
              let project = projects.first(where: { $0.id == projectID }),
              let worktree = project.worktrees.first(where: { $0.id == worktreeID }),
              !worktree.isPrimary else { return nil }
        return await GitBranchProtection.report(at: worktree.path, in: project.path).branch.deletableName
    }

    func remove(_ removal: Removal, branch: BranchRemoval) {
        remove(removal, branch: branch, discardingEdits: false)
    }

    func remove(_ removal: Removal, branch: BranchRemoval, discardingEdits: Bool) {
        guard !isBusy(removal) else {
            errorMessage = Self.busyRemovalMessage
            return
        }
        let titles = discardingEdits ? [] : dirtyPaneTitles(losing: removal).map(\.title)
        if !titles.isEmpty {
            discardRequest = DiscardRequest(windowID: activeWindow.id, titles: titles, action: .remove(removal, branch))
            return
        }
        Task {
            do { try await performRemoval(removal, branch: branch, discardingEdits: true) }
            catch let error as UnmergedBranchError { unmergedRemoval = UnmergedRemoval(removal: removal, error: error) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    func isBusy(_ removal: Removal) -> Bool {
        removal.projectID.map(busyProjects.contains) ?? false
    }

    func dirtyPaneTitles(losing removal: Removal) -> [(title: String, worktree: String)] {
        guard !paneEdits.isEmpty else { return [] }
        let worktrees: [Worktree]
        switch removal {
        case .project(let id): worktrees = projects.first { $0.id == id }?.worktrees ?? []
        case .worktree(let projectID, let worktreeID, _): worktrees = projects.first { $0.id == projectID }?.worktrees.filter { $0.id == worktreeID } ?? []
        case .terminal, .orphanWorktree: worktrees = []
        }
        return worktrees.flatMap { worktree in
            worktree.layouts.flatMap(\.panes).filter { paneEdits.isDirty($0.id) }.map { ($0.content.title, worktree.displayName) }
        }
    }

    static func unsavedPaneError(_ dirty: (title: String, worktree: String)) -> WorkspaceError {
        WorkspaceError(message: String(localized: "The pane “\(dirty.title)” of the worktree “\(dirty.worktree)” has unsaved changes. Save or close it in Heka first."))
    }

    func performRemoval(_ removal: Removal, branch: BranchRemoval) async throws {
        try await performRemoval(removal, branch: branch, discardingEdits: false)
    }

    func performRemoval(_ removal: Removal, branch: BranchRemoval, discardingEdits: Bool) async throws {
        guard !isBusy(removal) else { throw WorkspaceError(message: Self.busyRemovalMessage) }
        if !discardingEdits, let dirty = dirtyPaneTitles(losing: removal).first { throw Self.unsavedPaneError(dirty) }
        switch removal {
        case .project(let id): removeProject(id)
        case .terminal(let id): requestCloseTerminal(id)
        case .worktree(let projectID, let worktreeID, _):
            let cleanup = try await deleteWorktree(projectID: projectID, worktreeID: worktreeID, branch: branch, discardingEdits: discardingEdits)
            if let failure = cleanup.failure { throw WorkspaceError(message: failure) }
        case .orphanWorktree(let path, _): trashOrphanWorktree(at: path)
        }
    }

    private static var busyRemovalMessage: String {
        String(localized: "A Git operation is in progress on this project. Try again when it’s finished.")
    }

    @discardableResult func addTerminal(projectID: UUID, worktreeID: UUID, name: String = TerminalRecord.defaultName, command: [String] = [], select: Bool = true) throws -> TerminalContext {
        guard let p = projects.firstIndex(where: { $0.id == projectID }),
              let w = projects[p].worktrees.firstIndex(where: { $0.id == worktreeID }) else {
            throw WorkspaceError(message: String(localized: "Project or worktree not found."))
        }
        guard !removingWorktrees.contains(worktreeID) else { throw WorkspaceError(message: String(localized: "This worktree is being deleted.")) }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let terminal = TerminalRecord(name: trimmed.isEmpty ? TerminalRecord.defaultName : trimmed)
        projects[p].worktrees[w].terminals.append(terminal)
        reveal(projectID: projectID, worktreeID: worktreeID)
        if select, projects[p].workspace == activeWorkspaceID { selection = terminal.id }
        save()
        let context = context(for: terminal.id)!
        sessions.start(context, command: command)
        return context
    }

    @discardableResult func resume(_ conversation: AgentConversation, projectID: UUID, worktreeID: UUID, select: Bool = true) throws -> TerminalContext {
        guard let command = conversation.resumeCommand else { throw WorkspaceError(message: String(localized: "Unsupported session ID.")) }
        guard !sessions.liveNativeConversationIDs.contains(conversation.id) else {
            throw WorkspaceError(message: String(localized: "This conversation is already open in Heka’s native runtime."))
        }
        if let recent = recentResumes[conversation.id], ContinuousClock.now - recent.at < .seconds(30), context(for: recent.terminal) != nil,
           sessions.isRunning(recent.terminal) {
            throw WorkspaceError(message: String(localized: "This conversation was just resumed in another terminal."))
        }
        let context = try addTerminal(projectID: projectID, worktreeID: worktreeID, name: conversation.shortTitle, command: command, select: select)
        recentResumes = recentResumes.filter { ContinuousClock.now - $0.value.at < .seconds(30) }
        recentResumes[conversation.id] = (context.terminal.id, .now)
        return context
    }

    @discardableResult func splitTerminal(_ id: UUID, axis: SplitAxis, command: [String] = []) throws -> TerminalContext {
        guard let current = context(for: id) else { throw WorkspaceError(message: String(localized: "Terminal not found.")) }
        let added = try addTerminal(projectID: current.project.id, worktreeID: current.worktree.id, command: command)
        updateWorktree(current.worktree.id) { worktree in
            if let index = worktree.layouts.firstIndex(where: { $0.contains(id) }) {
                worktree.layouts[index] = worktree.layouts[index].splitting(id, with: added.terminal.id, axis: axis)
            } else {
                worktree.layouts.append(TerminalLayout.terminal(id).splitting(id, with: added.terminal.id, axis: axis))
            }
        }
        save()
        return context(for: added.terminal.id) ?? added
    }

    func layout(for terminalID: UUID) -> TerminalLayout {
        worktree(containing: terminalID)?.layout(containing: terminalID) ?? .terminal(terminalID)
    }

    func beginDragging(_ leafID: UUID) {
        let worktree = worktree(holding: leafID)
        dragExpiry?.cancel()
        draggedPane = nil
        draggedTerminal = leafID
        isDraggingPane = worktree?.terminals.contains { $0.id == leafID } == false
        draggedTerminalWorktree = worktree?.id
    }

    func beginDragging(_ content: PaneContent, in worktreeID: UUID) -> UUID {
        let pane = LayoutPane(content: content)
        draggedPane = (pane, worktreeID)
        draggedTerminal = pane.id
        isDraggingPane = true
        draggedTerminalWorktree = worktreeID
        dragExpiry?.cancel()
        dragExpiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            self?.endDragging()
        }
        return pane.id
    }

    func endDragging() {
        dragExpiry?.cancel()
        draggedTerminal = nil
        draggedTerminalWorktree = nil
        isDraggingPane = false
        draggedPane = nil
    }

    func acceptsTerminalInsert(in worktreeID: UUID) -> Bool {
        !isReadOnly && !isDraggingPane && (draggedTerminalWorktree ?? worktreeID) == worktreeID
    }

    func canMoveTerminal(_ id: UUID, beside target: UUID) -> Bool {
        guard !isReadOnly, id != target else { return false }
        if let draggedPane, draggedPane.pane.id == id { return worktree(draggedPane.worktreeID)?.hasLeaf(target) == true }
        return worktree(holding: id)?.hasLeaf(target) == true
    }

    @discardableResult func moveTerminal(_ id: UUID, beside target: UUID, edge: DropEdge, discardingEdits: Bool = false) -> Bool {
        guard canMoveTerminal(id, beside: target) else { return false }
        if let dragged = draggedPane, dragged.pane.id == id {
            draggedPane = nil
            return place(dragged.pane, beside: target, edge: edge, in: dragged.worktreeID)
        }
        guard let worktree = worktree(holding: id) else { return false }
        let layouts = worktree.layouts(moving: id, beside: target, edge: edge)
        if !discardingEdits, requestDiscard(of: worktree.layouts, replacedBy: layouts, action: .moveTerminal(id, target, edge)) { return false }
        apply(layouts, to: worktree)
        show(id, in: worktree.id)
        return true
    }

    @discardableResult func openPane(_ content: PaneContent, in worktreeID: UUID, reveal: Bool = true) -> Bool {
        guard !isReadOnly, let worktree = worktree(worktreeID) else { return false }
        guard let terminal = anchorTerminal(in: worktree) else {
            errorMessage = String(localized: "Open a terminal in this worktree first: a pane is shown beside a terminal.")
            return false
        }
        if let existing = worktree.layout(containing: terminal)?.panes.first(where: { $0.content == content }) {
            if reveal { show(existing.id, in: worktreeID) }
            return true
        }
        let target = focusedLayoutPane.flatMap { worktree.layout(containing: terminal)?.contains($0) == true ? $0 : nil } ?? terminal
        return place(LayoutPane(content: content), beside: target, edge: .trailing, in: worktreeID, reveal: reveal)
    }

    @discardableResult func openBrowser(_ url: String = "", in worktreeID: UUID, reveal: Bool = true) -> UUID? {
        let content = PaneContent.browser(BrowserPane(url: WebAddress.persistable(url)))
        guard openPane(content, in: worktreeID, reveal: reveal), let worktree = worktree(worktreeID) else { return nil }
        let anchor = anchorTerminal(in: worktree).flatMap { worktree.layout(containing: $0) }
        return (anchor ?? worktree.layouts.first)?.panes.first { $0.content == content }?.id
    }

    private func anchorTerminal(in worktree: Worktree) -> UUID? {
        let selected = selectedContext.flatMap { $0.worktree.id == worktree.id ? $0.terminal.id : nil }
        return selected ?? worktree.terminals.first?.id
    }

    func setBrowserURL(_ address: String, ofPane id: UUID) {
        let url = WebAddress.persistable(address)
        guard !isReadOnly, let worktree = worktree(holding: id), case .browser(var browser)? = worktree.layout(containing: id)?.pane(id)?.content,
              browser.url != url else { return }
        browser.url = url
        apply(worktree.layouts.map { $0.replacingPane(id, with: .browser(browser)) }, to: worktree)
    }

    func requestOpenFile(_ path: String, inPane id: UUID) {
        guard !isReadOnly, let title = pane(id)?.content.title else { return }
        if paneEdits.isDirty(id) {
            discardRequest = DiscardRequest(windowID: activeWindow.id, titles: [title], action: .openFile(id, path))
        } else {
            openFile(path, inPane: id)
        }
    }

    func openFile(_ path: String, inPane id: UUID) {
        guard !isReadOnly, let worktree = worktree(holding: id), case .file? = worktree.layout(containing: id)?.pane(id)?.content else { return }
        paneEdits.clear(id)
        apply(worktree.layouts.map { $0.replacingPane(id, with: .file(FilePane(path: path))) }, to: worktree)
    }

    func closePane(_ id: UUID) {
        guard !isReadOnly, let worktree = worktree(holding: id), worktree.layout(containing: id)?.pane(id) != nil else { return }
        if focusedPane == id { focusedPane = nil }
        apply(worktree.layouts(removing: id), to: worktree)
    }

    func requestClosePane(_ id: UUID) {
        guard !isReadOnly else { return }
        if paneEdits.isDirty(id), let title = pane(id)?.content.title {
            discardRequest = DiscardRequest(windowID: activeWindow.id, titles: [title], action: .closePane(id))
        } else {
            closePane(id)
        }
    }

    func requestCloseTerminal(_ id: UUID) {
        if let worktree = worktree(containing: id), requestDiscard(of: worktree.layouts, replacedBy: worktree.layouts(removing: id), action: .closeTerminal(id)) { return }
        closeTerminal(id)
    }

    func dirtyPaneTitles(losing terminalID: UUID) -> [String] {
        guard let worktree = worktree(containing: terminalID) else { return [] }
        return dirtyTitles(of: worktree.layouts, replacedBy: worktree.layouts(removing: terminalID))
    }

    func confirmDiscard() {
        guard let request = discardRequest else { return }
        discardRequest = nil
        switch request.action {
        case .closePane(let id): closePane(id)
        case .openFile(let id, let path): openFile(path, inPane: id)
        case .closeTerminal(let id): closeTerminal(id)
        case .moveTerminal(let id, let target, let edge): moveTerminal(id, beside: target, edge: edge, discardingEdits: true)
        case .remove(let removal, let branch): remove(removal, branch: branch, discardingEdits: true)
        }
    }

    private func requestDiscard(of old: [TerminalLayout], replacedBy new: [TerminalLayout], action: DiscardRequest.Action) -> Bool {
        let titles = dirtyTitles(of: old, replacedBy: new)
        guard !titles.isEmpty else { return false }
        discardRequest = DiscardRequest(windowID: activeWindow.id, titles: titles, action: action)
        return true
    }

    private func dirtyTitles(of old: [TerminalLayout], replacedBy new: [TerminalLayout]) -> [String] {
        guard !paneEdits.isEmpty else { return [] }
        let kept = Set(new.flatMap(\.panes).map(\.id))
        return old.flatMap(\.panes).filter { !kept.contains($0.id) && paneEdits.isDirty($0.id) }.map(\.content.title)
    }

    func pane(_ id: UUID) -> LayoutPane? {
        if let dragged = draggedPane, dragged.pane.id == id { return dragged.pane }
        return worktree(holding: id)?.layout(containing: id)?.pane(id)
    }

    func worktreePath(_ worktreeID: UUID) -> String? {
        worktree(worktreeID)?.path
    }

    func focusPane(_ id: UUID?) {
        activeWindow.focusPane(id)
    }

    private func place(_ pane: LayoutPane, beside target: UUID, edge: DropEdge, in worktreeID: UUID, reveal: Bool = true) -> Bool {
        guard let worktree = worktree(worktreeID), worktree.hasLeaf(target) else { return false }
        let existing = worktree.layout(containing: target)?.panes.first { $0.content == pane.content }
        let placed = LayoutPane(id: existing?.id ?? pane.id, content: pane.content)
        guard placed.id != target else {
            if reveal { show(placed.id, in: worktreeID) }
            return true
        }
        let layouts = worktree.layouts(moving: .pane(placed), beside: target, edge: edge)
        apply(layouts, to: worktree)
        if reveal { show(placed.id, in: worktreeID) }
        return true
    }

    private func apply(_ layouts: [TerminalLayout], to worktree: Worktree) {
        guard layouts != worktree.layouts else { return }
        updateWorktree(worktree.id) { $0.layouts = layouts }
        save()
    }

    private func show(_ leafID: UUID, in worktreeID: UUID) {
        guard let worktree = worktree(worktreeID) else { return }
        if worktree.terminals.contains(where: { $0.id == leafID }) {
            selection = leafID
            focusPane(nil)
            return
        }
        guard let layout = worktree.layout(containing: leafID) else { return }
        if selectedSubagent != nil || selection.map(layout.contains) != true { selection = layout.firstTerminalID }
        focusPane(leafID)
    }

    private func worktree(_ id: UUID) -> Worktree? {
        projects.lazy.flatMap(\.worktrees).first { $0.id == id }
    }

    private func worktree(holding leafID: UUID) -> Worktree? {
        projects.lazy.flatMap(\.worktrees).first { $0.hasLeaf(leafID) }
    }

    var isRevealPending: Bool {
        guard let pendingReveal else { return false }
        return Date.now.timeIntervalSince(pendingReveal.requestedAt) < PendingReveal.lifetime
    }

    func reveal(_ target: JumpTarget, revealingOnly: Bool = false) throws {
        guard let workspace = try workspace(of: target) else { return }
        guard workspace != activeWorkspaceID else {
            try place(target, revealingOnly: revealingOnly)
            return
        }
        guard workspace == HekaEnvironment.mainID || environmentName(workspace) != nil else {
            throw WorkspaceError(message: String(localized: "Heka can’t switch to this item’s workspace because it no longer exists. Check Settings → Workspaces."))
        }
        pendingReveal = PendingReveal(workspace: workspace, target: target, revealingOnly: revealingOnly)
        if let showWorkspace { showWorkspace(workspace) } else { switchEnvironment(to: workspace) }
    }

    func applyPendingReveal(afterSwitchingTo workspace: UUID) {
        guard let pending = pendingReveal else { return }
        pendingReveal = nil
        guard pending.workspace == workspace, Date.now.timeIntervalSince(pending.requestedAt) < PendingReveal.lifetime else { return }
        do { try place(pending.target, revealingOnly: pending.revealingOnly) }
        catch { errorMessage = error.localizedDescription }
    }

    private func workspace(of target: JumpTarget) throws -> UUID? {
        switch target {
        case .environment(let id): return id
        case .command, .settings, .toggleInspector, .showTasks, .showCoordination: return nil
        case .folder(let id): return try found(folders.first { $0.id == id }?.workspace)
        case .project(let id): return try found(projects.first { $0.id == id }?.workspace)
        case .worktreeGroup(let projectID, _), .worktree(let projectID, _): return try found(projects.first { $0.id == projectID }?.workspace)
        case .terminal(let id): return try found(context(for: id)?.workspaceID)
        case .pane(let id): return try found(projects.first { $0.worktrees.contains { $0.hasLeaf(id) } }?.workspace)
        }
    }

    private func found(_ workspace: UUID?) throws -> UUID {
        guard let workspace else { throw Self.jumpTargetMissing }
        return workspace
    }

    private func place(_ target: JumpTarget, revealingOnly: Bool) throws {
        switch target {
        case .environment, .command, .settings, .toggleInspector, .showTasks, .showCoordination:
            return
        case .folder(let id):
            guard folders.contains(where: { $0.id == id }) else { throw Self.jumpTargetMissing }
            revealFolder(id)
            activeWindow.selection.revealRequest = SidebarReveal(blockID: id)
        case .project(let id):
            guard let project = projects.first(where: { $0.id == id }) else { throw Self.jumpTargetMissing }
            if revealingOnly {
                if let folderID = project.folderID { revealFolder(folderID) }
                activeWindow.selection.revealRequest = SidebarReveal(blockID: id)
            } else {
                try openFirstTerminal(inProject: id)
            }
        case .worktreeGroup(let projectID, let groupID):
            guard let project = projects.first(where: { $0.id == projectID }),
                  project.worktreeGroups.contains(where: { $0.id == groupID }) else { throw Self.jumpTargetMissing }
            collapsed.subtract([projectID, groupID])
            if let folderID = project.folderID { revealFolder(folderID) }
            activeWindow.selection.revealRequest = SidebarReveal(blockID: groupID)
        case .worktree(let projectID, let worktreeID):
            guard let project = projects.first(where: { $0.id == projectID }),
                  let worktree = project.worktrees.first(where: { $0.id == worktreeID }),
                  !removingWorktrees.contains(worktreeID) else { throw Self.jumpTargetMissing }
            reveal(projectID: projectID, worktreeID: worktreeID)
            if revealingOnly {
                activeWindow.selection.revealRequest = SidebarReveal(blockID: worktreeID)
            } else if let terminal = worktree.terminals.first(where: { $0.id == selectedContext?.terminal.id }) ?? worktree.terminals.first {
                display(terminal.id, in: worktree)
            } else {
                guard !isReadOnly else {
                    throw WorkspaceError(message: String(localized: "The saved organization is unreadable. Fix it, then use Retry in the app before creating terminals."))
                }
                try addTerminal(projectID: projectID, worktreeID: worktreeID)
            }
        case .terminal(let id):
            guard let context = context(for: id), let worktree = worktree(containing: id) else { throw Self.jumpTargetMissing }
            reveal(projectID: context.project.id, worktreeID: context.worktree.id)
            if revealingOnly {
                activeWindow.selection.revealRequest = SidebarReveal(blockID: terminalBlocksByWorktree[context.worktree.id]?.first { $0.contains(id) }?.id ?? id)
            } else {
                display(id, in: worktree)
            }
        case .pane(let id):
            guard let worktree = worktree(holding: id), let projectID = projects.first(where: { $0.worktrees.contains { $0.id == worktree.id } })?.id else {
                throw Self.jumpTargetMissing
            }
            reveal(projectID: projectID, worktreeID: worktree.id)
            if revealingOnly {
                activeWindow.selection.revealRequest = SidebarReveal(blockID: worktree.id)
            } else {
                display(id, in: worktree)
            }
        }
        save()
    }

    private func display(_ leafID: UUID, in worktree: Worktree) {
        let layout = worktree.layout(containing: leafID) ?? .terminal(leafID)
        let isTerminal = worktree.terminals.contains { $0.id == leafID }
        let owner = displayOwnership.owner(of: layout.id).flatMap { id in windows.first { $0.id == id } }
        let window = owner ?? activeWindow!
        let terminal = isTerminal ? leafID : layout.firstTerminalID
        if window.selection.id != terminal || window.selectedSubagent != nil { window.selection.id = terminal }
        if !isTerminal { window.focusPane(leafID) }
        if window !== activeWindow { window.focusWindow?() }
    }

    private static var jumpTargetMissing: WorkspaceError {
        WorkspaceError(message: String(localized: "This item no longer exists. It was closed or removed while the palette was open. Pick another result."))
    }

    func recordRecentTerminal(of window: WindowState) {
        guard !restoring, let used = window.selectedContext?.terminal.id else { return }
        recentTerminals = Workspace.recentTerminals(recentTerminals, using: used)
    }

    func worktree(containing terminalID: UUID) -> Worktree? {
        projects.lazy.flatMap(\.worktrees).first { $0.terminals.contains { $0.id == terminalID } }
    }

    func addTerminalInCurrentContext(name: String, command: [String]) throws {
        let current = selectedContext.map { ($0.project.id, $0.worktree.id) }
        let fallback = visibleProjects.lazy.compactMap { project in
            (project.worktrees.first(where: \.isPrimary) ?? project.worktrees.first).map { (project.id, $0.id) }
        }.first
        guard let (projectID, worktreeID) = current ?? fallback else {
            throw WorkspaceError(message: String(localized: "Add a project first: sign-in happens in a Heka terminal."))
        }
        try addTerminal(projectID: projectID, worktreeID: worktreeID, name: name, command: command)
    }

    func closeTerminal(_ id: UUID) {
        let previous = context(for: id)
        let neighbour = worktree(containing: id)?.layout(containing: id)?.neighbour(of: id)
        sessions.close(id)
        collapsed.remove(id)
        recentTerminals.removeAll { $0 == id }
        if let worktreeID = worktree(containing: id)?.id {
            updateWorktree(worktreeID) { worktree in
                worktree.terminals.removeAll { $0.id == id }
                worktree.layouts = worktree.layouts(removing: id)
            }
        }
        let project = projects.first { $0.id == previous?.project.id }
        let replacement = neighbour
            ?? project?.worktrees.first(where: { $0.id == previous?.worktree.id })?.terminals.first?.id
            ?? project?.worktrees.flatMap(\.terminals).first?.id
        for window in windows where window !== activeWindow && window.persistedSelection == id { window.selection.id = replacement }
        if selection == id || selectedSubagent?.terminalID == id { selection = replacement }
        save()
    }

    func wakeProject(_ id: UUID) {
        do { try openFirstTerminal(inProject: id) }
        catch { errorMessage = error.localizedDescription }
    }

    private func openFirstTerminal(inProject id: UUID) throws {
        guard let project = projects.first(where: { $0.id == id }) else { throw WorkspaceError(message: String(localized: "Project not found.")) }
        if let open = project.openTerminal(preferring: selectedContext?.terminal.id, avoiding: removingWorktrees) {
            reveal(projectID: id, worktreeID: open.worktreeID)
            selection = open.terminalID
            save()
            return
        }
        guard !isReadOnly else {
            throw WorkspaceError(message: String(localized: "The saved organization is unreadable. Fix it, then use Retry in the app before creating terminals."))
        }
        guard let worktree = project.worktreeForNewTerminal(avoiding: removingWorktrees) else {
            throw WorkspaceError(message: String(localized: "This project has no worktree to open a terminal in."))
        }
        try addTerminal(projectID: id, worktreeID: worktree.id)
    }

    func isRemovingWorktree(containing terminalID: UUID) -> Bool {
        context(for: terminalID).map { removingWorktrees.contains($0.worktree.id) } ?? false
    }

    @discardableResult func createWorktree(projectID: UUID, branch: String, remote: String? = nil, command: [String] = [], select: Bool = true) async throws -> TerminalContext {
        guard !busyProjects.contains(projectID) else { throw WorkspaceError(message: String(localized: "A Git operation is already in progress on this project.")) }
        guard let project = projects.first(where: { $0.id == projectID }) else { throw WorkspaceError(message: String(localized: "Project not found.")) }
        busyProjects.insert(projectID)
        defer { busyProjects.remove(projectID) }
        let worktree: Worktree
        do { worktree = try await GitService.createWorktree(project: project, branch: branch, remote: remote) }
        catch let error as WorktreeCreationError {
            let recovered = await Task.detached {
                try? await GitService.existingWorktrees(project: project)
            }.value
            if let index = projects.firstIndex(where: { $0.id == projectID }),
               var partial = recovered?.first(where: { $0.path == error.path }),
               !projects[index].worktrees.contains(where: { $0.path == partial.path }) {
                partial.terminals = []
                projects[index].worktrees.append(partial)
                reveal(projectID: projectID, worktreeID: partial.id)
                save()
            }
            throw error
        }
        guard let index = projects.firstIndex(where: { $0.id == projectID }) else { throw WorkspaceError(message: String(localized: "The project was removed.")) }
        projects[index].worktrees.append(worktree)
        reveal(projectID: projectID, worktreeID: worktree.id)
        let terminal = worktree.terminals[0]
        if select, project.workspace == activeWorkspaceID { selection = terminal.id }
        save()
        let context = context(for: terminal.id)!
        sessions.start(context, command: command)
        return context
    }

    func availableBranches(projectID: UUID) async -> [BranchSuggestion] {
        guard let project = projects.first(where: { $0.id == projectID }) else { return [] }
        return (try? await GitService.availableBranches(project: project)) ?? []
    }

    func fetchRemotes(projectID: UUID) async throws {
        guard !busyProjects.contains(projectID) else { throw WorkspaceError(message: String(localized: "A Git operation is already in progress on this project.")) }
        guard let project = projects.first(where: { $0.id == projectID }) else { throw WorkspaceError(message: String(localized: "Project not found.")) }
        busyProjects.insert(projectID)
        defer { busyProjects.remove(projectID) }
        try await GitService.fetchRemotes(project: project)
    }

    @discardableResult func deleteWorktree(projectID: UUID, worktreeID: UUID, branch removal: BranchRemoval = .keep, discardingEdits: Bool = false,
                                           beforeClosingTerminals: () async -> Void = {}) async throws -> BranchCleanup {
        guard !busyProjects.contains(projectID) else { throw WorkspaceError(message: String(localized: "A Git operation is already in progress on this project.")) }
        guard let project = projects.first(where: { $0.id == projectID }),
              let worktree = project.worktrees.first(where: { $0.id == worktreeID }) else {
            throw WorkspaceError(message: String(localized: "Worktree not found."))
        }
        guard !worktree.isPrimary else { throw WorkspaceError(message: String(localized: "The project’s main folder can’t be deleted.")) }
        if !discardingEdits, let dirty = dirtyPaneTitles(losing: .worktree(projectID: projectID, worktreeID: worktreeID, name: worktree.displayName)).first {
            throw Self.unsavedPaneError(dirty)
        }
        try await GitInvoker.prepare(at: project.path)
        busyProjects.insert(projectID)
        removingWorktrees.insert(worktreeID)
        defer {
            busyProjects.remove(projectID)
            removingWorktrees.remove(worktreeID)
        }
        let protection = removal == .keep ? BranchProtectionReport(branch: .none, mergeCandidates: [])
            : await GitBranchProtection.report(at: worktree.path, in: project.path)
        let keptBranch = removal.confirmedBranch.flatMap(protection.branch.cleanup(confirming:))
        if removal.confirmedBranch == nil, let refusal = protection.branch.refusal { throw WorkspaceError(message: refusal) }
        let deletion = keptBranch == nil ? try await branchDeletion(protection, removal, at: project.path) : nil
        await beforeClosingTerminals()
        let started = worktree.terminals.filter { sessions.isRunning($0.id) }
        for terminal in started { sessions.close(terminal.id) }
        let forgottenTerminals = Set(worktree.terminals.map(\.id))
        terminalsBeingForgotten.formUnion(forgottenTerminals)
        let forgotten = forgetWorktree(worktreeID, of: projectID)
        do {
            try await GitService.removeWorktree(project: project, path: worktree.path)
            terminalsBeingForgotten.subtract(forgottenTerminals)
            pruneCoordination()
        } catch {
            if let forgotten { restoreWorktree(forgotten, of: projectID) }
            terminalsBeingForgotten.subtract(forgottenTerminals)
            for context in started.compactMap({ context(for: $0.id) }) { sessions.start(context) }
            throw error
        }
        if let keptBranch { return keptBranch }
        guard removal != .keep else { return .notRequested }
        guard let deletion else { return .untouched }
        return await deleteBranch(deletion, of: project)
    }

    private func branchDeletion(_ protection: BranchProtectionReport, _ removal: BranchRemoval, at path: String) async throws -> BranchDeletion? {
        guard let name = protection.branch.deletableName else { return nil }
        return try await GitService.deletion(of: name, removal, mergeCandidates: protection.mergeCandidates, at: path)
    }

    private func forgetWorktree(_ worktreeID: UUID, of projectID: UUID) -> ForgottenWorktree? {
        guard let p = projects.firstIndex(where: { $0.id == projectID }),
              let w = projects[p].worktrees.firstIndex(where: { $0.id == worktreeID }) else { return nil }
        let forgotten = ForgottenWorktree(worktree: projects[p].worktrees[w], index: w, selection: selection)
        for terminal in forgotten.worktree.terminals { sessions.close(terminal.id) }
        projects[p].worktrees.remove(at: w)
        if selectedContext == nil {
            selection = projects[p].worktrees.flatMap(\.terminals).first?.id
        }
        repairSelection()
        save()
        return forgotten
    }

    private func restoreWorktree(_ forgotten: ForgottenWorktree, of projectID: UUID) {
        guard let p = projects.firstIndex(where: { $0.id == projectID }),
              !projects[p].worktrees.contains(where: { $0.id == forgotten.worktree.id }) else { return }
        projects[p].worktrees.insert(forgotten.worktree, at: min(forgotten.index, projects[p].worktrees.count))
        if context(for: forgotten.selection) != nil { selection = forgotten.selection }
        save()
    }

    private func deleteBranch(_ deletion: BranchDeletion, of project: Project) async -> BranchCleanup {
        do {
            try await GitService.deleteBranch(deletion, at: project.path)
            return .deleted(deletion.name)
        } catch {
            return .kept(deletion.name, reason: error.localizedDescription)
        }
    }

    @discardableResult func addWorktreeGroup(_ name: String, projectID: UUID, moving worktreeID: UUID? = nil) throws -> UUID? {
        try requireAvailableGroupName(name, in: projectID)
        return addWorktreeGroup(name, projectID: projectID, moving: worktreeID.map { [$0] } ?? [])
    }

    @discardableResult func addWorktreeGroup(_ name: String, projectID: UUID, moving worktreeIDs: [UUID]) -> UUID? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = projects.firstIndex(where: { $0.id == projectID }),
              !projects[index].hasWorktreeGroup(named: name),
              worktreeIDs.allSatisfy({ id in projects[index].worktrees.contains { $0.id == id && !$0.isPrimary } }) else { return nil }
        let group = WorktreeGroup(name: name)
        projects[index].worktreeGroups.append(group)
        placeWorktrees(worktreeIDs, in: index, to: group.id)
        collapsed.remove(group.id)
        save()
        return group.id
    }

    func requireAvailableGroupName(_ name: String, in projectID: UUID, renaming groupID: UUID? = nil) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard projects.first(where: { $0.id == projectID })?.hasWorktreeGroup(named: name, excluding: groupID) == true else { return }
        throw WorkspaceError(message: String(localized: "A group named “\(name)” already exists in this project."))
    }

    @discardableResult func moveWorktree(_ worktreeID: UUID, to groupID: UUID?) -> Bool {
        moveWorktrees([worktreeID], to: groupID)
    }

    @discardableResult func moveWorktrees(_ worktreeIDs: [UUID], to groupID: UUID?) -> Bool {
        guard let first = worktreeIDs.first,
              let p = projects.firstIndex(where: { $0.worktrees.contains { $0.id == first } }),
              worktreeIDs.allSatisfy({ id in projects[p].worktrees.contains { $0.id == id && !$0.isPrimary } }),
              groupID == nil || projects[p].worktreeGroups.contains(where: { $0.id == groupID }) else { return false }
        let moved = worktreeIDs.filter { id in projects[p].worktrees.contains { $0.id == id && $0.groupID != groupID } }
        guard !moved.isEmpty else { return true }
        placeWorktrees(moved, in: p, to: groupID)
        if let groupID { collapsed.remove(groupID) }
        save()
        return true
    }

    private func placeWorktrees(_ worktreeIDs: [UUID], in p: Int, to groupID: UUID?) {
        for id in worktreeIDs {
            guard let w = projects[p].worktrees.firstIndex(where: { $0.id == id }) else { continue }
            var worktree = projects[p].worktrees[w]
            worktree.groupID = groupID
            projects[p].worktrees = projects[p].worktrees.removingAndAppending(at: w, worktree)
        }
    }

    func reorderFolders(_ visible: [UUID], from source: IndexSet, to destination: Int) {
        reorder(\.folders, visible, from: source, to: destination)
    }

    func reorderProjects(_ visible: [UUID], from source: IndexSet, to destination: Int) {
        reorder(\.projects, visible, from: source, to: destination)
    }

    func reorderWorktreeGroups(in projectID: UUID, _ visible: [UUID], from source: IndexSet, to destination: Int) {
        guard let p = projects.firstIndex(where: { $0.id == projectID }) else { return }
        reorder(\.projects[p].worktreeGroups, visible, from: source, to: destination)
    }

    func reorderWorktrees(in projectID: UUID, _ visible: [UUID], from source: IndexSet, to destination: Int) {
        guard let p = projects.firstIndex(where: { $0.id == projectID }) else { return }
        reorder(\.projects[p].worktrees, visible, from: source, to: destination)
    }

    func terminalBlocks(in worktreeID: UUID, matching query: String) -> [SidebarTerminalBlock] {
        guard !query.isEmpty else { return terminalBlocksByWorktree[worktreeID] ?? [] }
        guard let worktree = projects.lazy.flatMap(\.worktrees).first(where: { $0.id == worktreeID }) else { return [] }
        return worktree.terminalBlocks(showing: worktree.terminals.filter { $0.name.localizedStandardContains(query) })
    }

    func reorderTerminalBlocks(in worktreeID: UUID, _ blocks: [SidebarTerminalBlock], from source: IndexSet, to destination: Int) {
        reorderTerminals(in: worktreeID) { blocks.reordering($0, from: source, to: destination) }
    }

    func insertTerminal(_ id: UUID, in worktreeID: UUID, _ blocks: [SidebarTerminalBlock], at destination: Int) {
        reorderTerminals(in: worktreeID) { blocks.reordering($0, moving: id, to: destination) }
    }

    private func reorderTerminals(in worktreeID: UUID, _ reordering: ([TerminalRecord]) -> [TerminalRecord]?) {
        guard !isReadOnly, let worktree = projects.lazy.flatMap(\.worktrees).first(where: { $0.id == worktreeID }),
              let reordered = reordering(worktree.terminals) else { return }
        updateWorktree(worktreeID) { $0.terminals = reordered }
        save()
    }

    private func reorder<Element: Identifiable>(_ elements: ReferenceWritableKeyPath<WorkspaceStore, [Element]>, _ visible: [Element.ID],
                                                from source: IndexSet, to destination: Int) {
        guard !isReadOnly, let reordered = self[keyPath: elements].moving(visible, from: source, to: destination) else { return }
        self[keyPath: elements] = reordered
        save()
    }

    func removeWorktreeGroup(_ id: UUID) {
        guard let index = projects.firstIndex(where: { $0.worktreeGroups.contains { $0.id == id } }) else { return }
        projects[index].worktreeGroups.removeAll { $0.id == id }
        for w in projects[index].worktrees.indices where projects[index].worktrees[w].groupID == id {
            projects[index].worktrees[w].groupID = nil
        }
        collapsed.remove(id)
        save()
    }

    func refreshWorktrees(_ id: UUID) async {
        guard !busyProjects.contains(id), let project = projects.first(where: { $0.id == id }) else { return }
        guard let discovered = try? await GitService.existingWorktrees(project: project),
              !busyProjects.contains(id),
              let index = projects.firstIndex(where: { $0.id == id }) else { return }
        let added = discovered.filter { worktree in !projects[index].worktrees.contains { $0.path == worktree.path } }
        guard !added.isEmpty else { return }
        projects[index].worktrees.append(contentsOf: added)
        collapsed.formUnion(added.map(\.id))
        save()
    }

    func adoptWorktrees(in directories: [URL]) async {
        orphanScan += 1
        let scan = orphanScan
        let discovered = await WorktreeFolder.scan(directories, repositories: projects.map(\.path))
        guard scan == orphanScan else { return }
        let unknown = discovered.filter { !isKnownWorktree($0.path) }
        let owners = Set(unknown.compactMap { worktree in projects.first { $0.path == worktree.repositoryPath }?.id })
        for id in owners { await refreshWorktrees(id) }
        guard scan == orphanScan else { return }
        let orphans = unknown.filter { !isKnownWorktree($0.path) && !belongsToBusyProject($0) }
        orphanOwners = Dictionary(orphans.map { ($0.path, environmentID(forPath: $0.path)) }, uniquingKeysWith: { first, _ in first })
        if orphanWorktrees != orphans { orphanWorktrees = orphans }
    }

    func addRepository(of orphan: DiscoveredWorktree) {
        guard let repositoryPath = orphan.repositoryPath else { return }
        do { try addProject(URL(fileURLWithPath: repositoryPath)) }
        catch { errorMessage = error.localizedDescription }
    }

    static func ownRegistration(ofWorktreeAt path: String) -> URL? {
        GitRepository.registeredWorktree(at: path, in: path)?.gitDirectory
    }

    private func trashOrphanWorktree(at path: String) {
        guard let orphan = orphanWorktrees.first(where: { $0.path == path }) else { return }
        let registration = Self.ownRegistration(ofWorktreeAt: orphan.path)
        let placement = routing.placement(ofHostPath: orphan.path)
        do {
            try trash(orphan.path, in: placement)
            orphanScan += 1
            orphanWorktrees.removeAll { $0.path == orphan.path }
            if let registration { try? trash(registration.path, in: placement) }
        } catch { errorMessage = error.localizedDescription }
    }

    private func trash(_ path: String, in placement: EnvironmentRouting.Placement) throws {
        guard isTrashable(path, in: placement) else { throw Self.unsafeTrash }
        guard case .environment(let id) = placement else {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
            return
        }
        let home = routing.canonicalHome(of: id)
        do {
            try EnvironmentPathGuard.moveOut(path, below: home, staging: EnvironmentPathGuard.stagingDirectory(forHome: home)) { staged in
                try FileManager.default.trashItem(at: staged, resultingItemURL: nil)
            }
        } catch is POSIXError {
            throw Self.unsafeTrash
        }
    }

    func isTrashable(_ path: String, in expected: EnvironmentRouting.Placement) -> Bool {
        let placement = routing.placement(ofHostPath: path)
        guard placement == expected else { return false }
        guard case .environment(let id) = placement else { return placement == .host }
        let home = routing.canonicalHome(of: id)
        return EnvironmentPathGuard.realpath(path) == EnvironmentPathMap.normalized(path)
            && EnvironmentPathGuard.isPath(path, inside: home) && path != home
            && !EnvironmentPathGuard.hasSymbolicLink(in: path, below: home)
    }

    private static var unsafeTrash: WorkspaceError {
        WorkspaceError(message: String(localized: "This folder changed inside the environment and can’t be moved to the Trash safely."))
    }

    private func isKnownWorktree(_ path: String) -> Bool {
        projects.contains { $0.worktrees.contains { $0.path == path } }
    }

    private func belongsToBusyProject(_ worktree: DiscoveredWorktree) -> Bool {
        busyProjects.contains { id in projects.first { $0.id == id }?.path == worktree.repositoryPath }
    }

    @discardableResult private func updateTerminals(_ update: (inout TerminalRecord) -> Bool) -> Bool {
        var changed = false
        for p in projects.indices {
            for w in projects[p].worktrees.indices {
                for t in projects[p].worktrees[w].terminals.indices {
                    var terminal = projects[p].worktrees[w].terminals[t]
                    guard update(&terminal) else { continue }
                    projects[p].worktrees[w].terminals[t] = terminal
                    changed = true
                }
            }
        }
        return changed
    }

    private func updateWorktree(_ id: UUID, _ update: (inout Worktree) -> Void) {
        for p in projects.indices {
            if let w = projects[p].worktrees.firstIndex(where: { $0.id == id }) { update(&projects[p].worktrees[w]) }
        }
    }

    private func reveal(projectID: UUID, worktreeID: UUID) {
        collapsed.remove(projectID)
        collapsed.remove(worktreeID)
        if let groupID = projects.first(where: { $0.id == projectID })?.worktrees.first(where: { $0.id == worktreeID })?.groupID {
            collapsed.remove(groupID)
        }
        if let folder = projects.first(where: { $0.id == projectID })?.folderID { revealFolder(folder) }
    }

    private func revealFolder(_ id: UUID) {
        collapsed.remove(id)
        for ancestor in folders.ancestors(of: id) { collapsed.remove(ancestor) }
    }

    func repairSelection() {
        let first = visibleProjects.flatMap(\.worktrees).flatMap(\.terminals).first?.id
        for window in everyWindow where window.selectedContext?.workspaceID != activeWorkspaceID && (window.selection.id != nil || window === activeWindow)
            && !selectsVisibleProject(window) {
            window.selection.id = first
        }
    }

    private func restore(_ snapshot: Workspace) {
        restoring = true
        folders = snapshot.folders
        projects = snapshot.projects.map { project in
            var project = project
            project.folderID = existingFolderID(project.folderID)
            return project
        }
        environmentViews = snapshot.environmentViews
        recentTerminals = snapshot.recentTerminals
        var view = EnvironmentView(selection: snapshot.selection, collapsed: snapshot.collapsed)
        if activeWorkspaceID != HekaEnvironment.mainID {
            environmentViews[HekaEnvironment.mainID] = view
            view = environmentViews[activeWorkspaceID] ?? EnvironmentView()
        }
        collapsed = view.collapsed
        selection = view.selection
        restoring = false
        repairStaleSelections()
    }

    func save() {
        guard canSave, !restoring else { return }
        paneEdits.prune(keeping: Set(projects.flatMap(\.worktrees).flatMap(\.layouts).flatMap(\.panes).map(\.id)))
        revision += 1
        hasUnsavedChanges = true
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            try? await self?.persistSnapshot()
        }
    }

    func waitForGitOperations(upTo limit: Duration) async {
        let deadline = ContinuousClock.now + limit
        while !busyProjects.isEmpty, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func flushPersistence() async throws {
        pendingSave?.cancel()
        pendingSave = nil
        do { try await coordination.flush() } catch {
            try await persistSnapshot()
            throw error
        }
        try await persistSnapshot()
    }

    private func pruneCoordination() {
        guard !coordination.state.isEmpty else { return }
        coordination.prune(keeping: Set(projects.lazy.flatMap(\.worktrees).flatMap(\.terminals).map(\.id)).union(terminalsBeingForgotten))
    }

    private func persistSnapshot() async throws {
        guard canSave, hasUnsavedChanges else { return }
        let requestedRevision = revision
        let snapshot = state
        do {
            try await writer.write(snapshot, revision: requestedRevision)
            persistedRevision = max(persistedRevision, requestedRevision)
            hasUnsavedChanges = revision > persistedRevision
            if requestedRevision >= failedRevision { persistenceError = nil }
        } catch {
            guard requestedRevision > persistedRevision else { return }
            failedRevision = max(failedRevision, requestedRevision)
            persistenceError = String(localized: "Unsaved changes: \(error.localizedDescription)")
            throw WorkspaceError(message: String(localized: "The operation was applied in memory, but saving it failed. Retry saving in the app before running the command again. \(error.localizedDescription)"))
        }
    }
}

extension WorkspaceStore: TerminalSessionsDelegate {
    func terminalSessionsDidChangeAgents() {
        updateWorkInProgress()
        agentsObserved()
    }

    func terminalSessionsDidRefreshAgents() {
        recordAgentSessions()
        agentsObserved()
    }
}

struct FolderConversion: Sendable {
    struct Placement: Sendable {
        let projectID: UUID
        let folderID: UUID?
        let workspaceID: UUID?
    }

    let workspace: HekaWorkspace
    let folder: ProjectFolder
    let folderIndex: Int
    let descendants: [ProjectFolder]
    let placements: [Placement]
    let previousWorkspaceID: UUID
    let wasCollapsed: Bool
}

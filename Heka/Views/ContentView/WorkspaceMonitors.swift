import SwiftUI

struct WorkspaceMonitors: ViewModifier {
    @Environment(SettingsStore.self) private var settings
    @Environment(UsageStore.self) private var usage
    @Environment(EnvironmentStore.self) private var environments
    @Environment(DiffNotes.self) private var diffNotes: DiffNotes?

    let store: WorkspaceStore
    let gitActionQueues: GitActionQueues
    let isLeader: Bool

    private var isRunning: Bool { store.hasVisibleWindow && isLeader }

    private var repositoryWatch: RepositoryWatch {
        RepositoryWatch(worktreePaths: store.projects.flatMap(\.worktrees).map(\.path), isVisible: isRunning,
                        hasSessions: store.sessions.hasSessions)
    }

    private var watchedWorktreesDirectories: [URL] {
        settings.watchedWorktreesDirectories(environments: environments.environments.filter(\.isContainer).map(\.id))
    }

    private var worktreeFolderWatch: WorktreeFolderWatch {
        WorktreeFolderWatch(creationDirectory: settings.creationWorktreesDirectory,
                            directories: watchedWorktreesDirectories, isVisible: isRunning)
    }

    private var worktreeFolderScan: WorktreeFolderScan {
        let projects = store.projects
        return WorktreeFolderScan(directories: watchedWorktreesDirectories,
                                  knownPaths: projects.map(\.path) + projects.flatMap(\.worktrees).map(\.path),
                                  isVisible: isRunning)
    }

    func body(content: Content) -> some View {
        content
            .task(id: repositoryWatch, priority: .utility) { await watchRepositories(repositoryWatch) }
            .task(id: worktreeFolderWatch, priority: .utility) { await watchWorktreeFolders(worktreeFolderWatch) }
            .task(id: worktreeFolderScan, priority: .utility) {
                guard worktreeFolderScan.isVisible else { return }
                await store.adoptWorktrees(in: worktreeFolderScan.directories)
            }
            .task(id: isRunning, priority: .utility) {
                guard isRunning else { return }
                await usage.monitor()
            }
            .task(id: isRunning, priority: .utility) {
                guard isRunning else { return }
                await watchConversationTitles()
            }
            .task(id: isRunning, priority: .utility) {
                guard isRunning else { return }
                await store.sessions.watchAgents()
            }
    }

    private func watchRepositories(_ watch: RepositoryWatch) async {
        gitActionQueues.prune(keepingRootsOf: watch.worktreePaths)
        diffNotes?.prune(keeping: Set(store.projects.flatMap { $0.worktrees.map(\.id) }))
        await GitRootCache.shared.prune(keepingPathsIn: watch.worktreePaths)
        await GitFilterGuard.shared.prune(keepingRootsOf: watch.worktreePaths)
        await BranchMergeCache.shared.prune(keepingRootsOf: watch.worktreePaths)
        guard watch.isVisible else { return }
        let repositories = await GitRepository.repositories(containing: watch.worktreePaths)
        let metadata = Array(Set(repositories.map(\.commonDirectory.path)))
        for await _ in FileEvents.changes(in: metadata, latency: .milliseconds(300), every: watch.hasSessions ? .seconds(2) : nil) {
            await store.sessions.refreshRepositories(worktreePaths: watch.worktreePaths)
        }
    }

    private func watchWorktreeFolders(_ watch: WorktreeFolderWatch) async {
        guard watch.isVisible else { return }
        try? FileManager.default.createDirectory(at: watch.creationDirectory, withIntermediateDirectories: true)
        for await _ in FileEvents.entries(of: watch.directories, every: .seconds(30)).dropFirst() {
            await store.adoptWorktrees(in: watch.directories)
        }
    }

    private func watchConversationTitles() async {
        while !Task.isCancelled {
            store.applyConversationTitles(await store.sessions.conversationTitles())
            do { try await Task.sleep(for: .seconds(5)) }
            catch { break }
        }
    }
}

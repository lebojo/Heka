import Foundation

enum RemoteScope {
    static func resolved(_ requested: UUID?, among environments: [UUID]) -> UUID {
        guard let requested, environments.contains(requested) else { return HekaEnvironment.mainID }
        return requested
    }

    static func workspace(_ workspace: Workspace, in environmentID: UUID) -> Workspace {
        Workspace(folders: workspace.folders(in: environmentID), projects: workspace.projects(in: environmentID),
                  selection: nil, collapsed: []).withoutPanes
    }

    static func environment(of id: UUID, in workspace: Workspace) -> UUID? {
        if let folder = workspace.folders.first(where: { $0.id == id }) { return folder.workspace }
        return workspace.projects.first { project in
            project.id == id
                || project.worktreeGroups.contains { $0.id == id }
                || project.worktrees.contains { $0.id == id || $0.terminals.contains { $0.id == id } }
        }?.workspace
    }

    static func permits(_ request: RemoteRequest, in environment: UUID, workspace: Workspace,
                        execution: UUID? = nil,
                        environmentOfHostPath: (String) -> UUID? = { _ in HekaEnvironment.mainID }) -> Bool {
        let itemsBelong = request.targets.allSatisfy { id in
            Self.environment(of: id, in: workspace).map { $0 == environment } ?? true
        }
        let pathsBelong = request.hostPaths.allSatisfy { environmentOfHostPath($0) == (execution ?? environment) }
        return itemsBelong && pathsBelong
    }
}

extension RemoteRequest {
    var changesTheMac: Bool {
        switch self {
        case .scoped(_, let request): request.changesTheMac
        case .watch, .workspace, .children, .text, .git, .github, .diff, .branches, .comparison, .comparisonDiff, .conversations,
             .projectBranches, .deletableBranch, .fixOptions:
            false
        case .streamInput, .resizeTerminal, .input, .newTerminal, .resume, .launchAgent, .sendMessage, .interrupt, .respondApproval, .setAgentOptions,
             .setAgentMode, .performPanel, .closePanel, .addFolder, .rename, .moveProject, .addWorktreeGroup, .createWorktree,
             .fetchRemotes, .refreshWorktrees, .moveFolder, .removeFolder, .moveWorktree, .removeWorktreeGroup, .useAutomaticName,
             .gitAction, .cancelGitActions, .replyToReview, .draftReply, .agentAction, .remove:
            true
        }
    }

    var hostPaths: [String] {
        switch self {
        case .scoped(_, let request): request.hostPaths
        case .deletableBranch(.orphanWorktree(let path, _)), .remove(.orphanWorktree(let path, _), _): [path]
        default: []
        }
    }

    var targets: [UUID] {
        switch self {
        case .scoped(_, let request): request.targets
        case .watch, .workspace, .deletableBranch(.orphanWorktree), .remove(.orphanWorktree, _): []
        case .streamInput(_, let terminal, _, _), .resizeTerminal(let terminal, _), .children(let terminal, _), .text(let terminal, _),
             .git(let terminal), .github(let terminal), .diff(let terminal, _, _), .branches(let terminal), .comparison(let terminal, _),
             .comparisonDiff(let terminal, _, _), .conversations(let terminal, _), .resume(let terminal, _), .launchAgent(let terminal, _),
             .sendMessage(let terminal, _), .interrupt(let terminal), .respondApproval(let terminal, _, _), .setAgentOptions(let terminal, _, _), .setAgentMode(let terminal, _),
             .performPanel(let terminal, _), .closePanel(let terminal, _), .useAutomaticName(let terminal), .input(let terminal, _, _),
             .gitAction(let terminal, _, _), .cancelGitActions(let terminal, _), .replyToReview(let terminal, _, _, _), .draftReply(let terminal, _),
             .agentAction(let terminal, _, _), .fixOptions(let terminal, _):
            [terminal]
        case .newTerminal(let project, let worktree, _): [project, worktree]
        case .addFolder(_, let parent, _): parent.map { [$0] } ?? []
        case .rename(let id, _, _): [id]
        case .moveProject(let project, let folder): [project] + (folder.map { [$0] } ?? [])
        case .addWorktreeGroup(_, let project, let worktree): [project] + (worktree.map { [$0] } ?? [])
        case .createWorktree(let project, _, _, _, _), .projectBranches(let project), .fetchRemotes(let project), .refreshWorktrees(let project): [project]
        case .moveFolder(let folder, let parent): [folder] + (parent.map { [$0] } ?? [])
        case .removeFolder(let folder): [folder]
        case .moveWorktree(let worktree, let group): [worktree] + (group.map { [$0] } ?? [])
        case .removeWorktreeGroup(let group): [group]
        case .deletableBranch(let removal), .remove(let removal, _): removal.targets
        }
    }
}

private extension Removal {
    var targets: [UUID] {
        switch self {
        case .project(let id), .terminal(let id): [id]
        case .worktree(let projectID, let worktreeID, _): [projectID, worktreeID]
        case .orphanWorktree: []
        }
    }
}

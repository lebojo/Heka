import Foundation
import AppKit

@MainActor final class AgentBridge {
    static let concurrentRequestLimit = 32

    let directory: URL
    let store: WorkspaceStore
    var automations: AutomationEngine?
    private var watcher: FileSystemWatcher?
    private var active: Set<UUID> = []
    private var delivered: Set<UUID> = []
    private var environmentWatchers: [UUID: FileSystemWatcher] = [:]
    private var environmentOfRequest: [UUID: UUID] = [:]
    private var formatOfRequest: [UUID: AgentOutputFormat] = [:]
    private var finishedContainerRequests = ContainerMailbox.Finished()
    private var scanningEnvironments: Set<UUID> = []
    private var skillInstalledIn: Set<UUID> = []
    private var environmentPolling: Task<Void, Never>?

    init(store: WorkspaceStore) throws {
        self.store = store
        let instances = WorkspaceDisk.instancesDirectory
        directory = instances.appendingPathComponent(String(ProcessInfo.processInfo.processIdentifier), isDirectory: true)
        AgentCLI.liveInstances(in: instances)
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: instances, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let bin = directory.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try Self.installLauncher(at: bin.appendingPathComponent("heka"))
        store.sessions.environment = [
            "HEKA_INSTANCE": directory.path,
            "HEKA_CLI": bin.appendingPathComponent("heka").path,
            "PATH": bin.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        ]
        RuntimeExecutable.share(["HEKA_INSTANCE": directory.path, "HEKA_CLI": bin.appendingPathComponent("heka").path, "PATH": bin.path])
        do {
            watcher = try FileSystemWatcher(directory, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.drain() }
            }
        } catch { throw WorkspaceError(message: String(localized: "Couldn’t set up the heka command.")) }
        #if DEBUG
        if ProcessInfo.processInfo.environment["HEKA_STATE_DIRECTORY"] != nil {
            let stateDirectory = WorkspaceDisk.applicationDirectory
            try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
            try directory.path.write(to: stateDirectory.appendingPathComponent("instance-path"), atomically: true, encoding: .utf8)
        }
        #endif
        drain()
        startEnvironmentSupport()
    }

    func stop() {
        watcher?.cancel()
        watcher = nil
        environmentPolling?.cancel()
        environmentPolling = nil
        for watcher in environmentWatchers.values { watcher.cancel() }
        environmentWatchers = [:]
        for (id, environmentID) in environmentOfRequest {
            let output = AgentCLI.failureOutput(String(localized: "The app was closed before responding.")) + "\n"
            try? ContainerMailbox.reply(output, exitCode: 1, to: id, in: EnvironmentDisk.mailbox(for: environmentID))
        }
        try? FileManager.default.removeItem(at: directory)
    }

    private func drain() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "request" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !active.contains(id) else { continue }
            active.insert(id)
            Task { await process(file, id: id) }
        }
    }

    private func process(_ file: URL, id: UUID) async {
        defer { active.remove(id); try? FileManager.default.removeItem(at: file) }
        let response: BridgeResponse
        var callerProcessID: Int32?
        do {
            let request = try await BridgeMailbox.request(at: file)
            guard request.id == id else { throw WorkspaceError(message: String(localized: "Invalid request ID.")) }
            callerProcessID = request.callerProcessID
            try request.validate()
            response = try await reply(to: request, scope: hostScope(for: request.callerTerminalID, workspace: request.callerWorkspaceID))
        } catch { response = BridgeResponse(ok: false, message: error.localizedDescription) }
        removeExpiredResponses()
        guard delivered.remove(id) == nil, Self.isRunning(callerProcessID) else {
            if !response.ok, let message = response.message { store.errorMessage = message }
            return
        }
        do {
            try await BridgeMailbox.write(response, to: responseFile(for: id))
        } catch { store.errorMessage = String(localized: "Couldn’t reply to heka: \(error.localizedDescription)") }
    }

    private func reply(to request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        var request = request
        if scope.context(store.context(for: request.callerTerminalID)) == nil { request.callerTerminalID = nil }
        var response = scope.presented(try await execute(request, scope: scope))
        if CoordinationCommand.actions.contains(request.action), store.coordination.hasUnsavedChanges {
            do { try await store.coordination.flush() } catch {
                response.ok = false
                response.message = String(localized: "The command was carried out, but Heka couldn’t save it: \(error.localizedDescription) Use Retry in the app instead of running the command again.")
            }
        }
        guard !Self.leavesWorkspaceUnchanged(request.action) else { return response }
        do { try await store.flushPersistence() } catch {
            response.ok = false
            response.message = String(localized: "The command was carried out, but Heka couldn’t save it: \(error.localizedDescription) Use Retry in the app instead of running the command again.")
        }
        return response
    }

    private static func isRunning(_ caller: Int32?) -> Bool {
        caller.map(AgentCLI.isRunning) ?? true
    }

    private func removeExpiredResponses() {
        let expiry = Date.now.addingTimeInterval(-BridgeRequest.longestResponseTimeout)
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "response" {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, modified < expiry else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func responseFile(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).response")
    }

    private func deliveryMarker(for id: UUID) -> URL {
        environmentOfRequest[id].map { ContainerMailbox.replyMarker(for: id, in: EnvironmentDisk.mailbox(for: $0)) } ?? responseFile(for: id)
    }

    private func write(_ response: BridgeResponse, for id: UUID) async throws {
        guard let environmentID = environmentOfRequest[id] else {
            try await BridgeMailbox.write(response, to: responseFile(for: id))
            return
        }
        try ContainerMailbox.reply(try Self.output(of: response, as: formatOfRequest[id] ?? .json), exitCode: response.ok ? 0 : 1, to: id, in: EnvironmentDisk.mailbox(for: environmentID))
    }

    private static func output(of response: BridgeResponse, as format: AgentOutputFormat) throws -> String {
        format.render(try JSONEncoder().encode(response)) + "\n"
    }

    private func replyBeforeClosingCaller(_ response: BridgeResponse, to id: UUID) async {
        var response = response
        response.closesCaller = true
        let file = deliveryMarker(for: id)
        do { try await write(response, for: id) } catch { return }
        delivered.insert(id)
        let deadline = ContinuousClock.now + .seconds(5)
        while FileManager.default.fileExists(atPath: file.path), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(200))
    }

    private func execute(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        #if DEBUG
        if request.action.hasPrefix("debug."), ProcessInfo.processInfo.environment["HEKA_STATE_DIRECTORY"] != nil {
            return try await DevelopmentCapture.execute(request, store: store)
        }
        #endif
        if request.action == "list" { return BridgeResponse(ok: true, workspace: scope.workspace(store.state).withoutPanes) }
        if CoordinationCommand.actions.contains(request.action) { return try await CoordinationService(store: store, sendNotice: CoordinationService.typingNotices(in: store)).execute(request, scope: scope) }
        switch request.action {
        case "terminal.send": return try await sendInput(request, scope: scope)
        case "terminal.read": return try await readOutput(request, scope: scope)
        case "terminal.wait": return try await waitForTerminal(request, scope: scope)
        default: break
        }
        if request.action.hasPrefix("browser.") {
            if let refusal = scope.browserRefusal { throw WorkspaceError(message: refusal) }
            return try await executeBrowser(request, scope: scope)
        }
        if request.action.hasPrefix("automation.") { return try await automation(request, scope: scope) }
        guard !store.isReadOnly else { throw WorkspaceError(message: String(localized: "The saved organization is unreadable. Fix it, then use Retry in the app before creating terminals.")) }
        if request.action == "project.add", let path = request.path {
            if scope.isHost, store.routing.isEnvironmentPath(path) {
                throw WorkspaceError(message: String(localized: "This folder belongs to a container environment. Run heka project add from a terminal of that environment."))
            }
            let url = URL(fileURLWithPath: path)
            let existing = projects(in: scope).first { $0.path == WorkspacePath.canonical(url) }
            let workspaceID = existing?.workspace ?? store.context(for: request.callerTerminalID)?.workspaceID ?? scope.environmentID
            let project = try store.addProject(url, environmentID: workspaceID)
            return BridgeResponse(ok: true, projectID: project.id, worktreeID: project.worktrees.first?.id, path: project.path)
        }
        if request.action == "terminal.close" { return try await closeTerminal(request, scope: scope) }
        let location = location(of: request.directory, scope: scope)
        if request.action == "worktree.delete" { return try await deleteWorktree(request, currentLocation: location, scope: scope) }
        if request.action.hasPrefix("group.") { return try manageGroup(request, location: location, scope: scope) }
        let request = resolvingContext(of: request, location: location, scope: scope)
        guard let projectID = request.projectID,
              let project = projects(in: scope).first(where: { $0.id == projectID }) else {
            throw WorkspaceError(message: String(localized: "Project not found. Use --project UUID, or run the command from a Heka terminal or from the folder of a project open in Heka."))
        }
        if request.action == "agent.create" {
            let response = try await createAgent(request, in: project)
            if let id = response.terminalID { CoordinationService(store: store, sendNotice: CoordinationService.typingNotices(in: store)).adopt(id, by: request.callerTerminalID) }
            return response
        }
        let context: TerminalContext
        switch request.action {
        case "terminal.create":
            guard let worktreeID = request.worktreeID ?? project.worktrees.first?.id, project.worktrees.contains(where: { $0.id == worktreeID }) else {
                throw WorkspaceError(message: String(localized: "Worktree not found. Get its UUID with heka list."))
            }
            try store.sessions.requireUsableAccount(forCommand: request.command, in: project.environment)
            context = try store.addTerminal(projectID: projectID, worktreeID: worktreeID, command: request.command, select: false)
            if let name = request.name { store.rename(context.terminal.id, to: name) }
        case "worktree.create":
            guard let branch = request.branch else { throw WorkspaceError(message: String(localized: "A branch name is required: --branch feature/my-task.")) }
            if let reference = request.group { _ = try targetGroup(reference, in: project, scope: scope) }
            try store.sessions.requireUsableAccount(forCommand: request.command, in: project.environment)
            context = try await store.createWorktree(projectID: projectID, branch: branch, command: request.command, select: false)
            if let name = request.name { store.rename(context.terminal.id, to: name) }
        default:
            throw WorkspaceError(message: String(localized: "Unknown command: \(request.action)"))
        }
        CoordinationService(store: store, sendNotice: CoordinationService.typingNotices(in: store)).adopt(context.terminal.id, by: request.callerTerminalID)
        var response = BridgeResponse(ok: true, projectID: context.project.id, worktreeID: context.worktree.id,
                                      terminalID: context.terminal.id, path: context.worktree.path)
        if let reference = request.group {
            response.groupID = place(context.worktree.id, inGroup: reference, of: context.project.id, scope: scope)
            if response.groupID == nil {
                response.message = String(localized: "The worktree was created, but it couldn’t be put in the group “\(reference)”. Use heka group add.")
            }
        }
        return response
    }

    private func automation(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        guard let engine = automations else { throw WorkspaceError(message: String(localized: "Automations aren’t available yet. Try again in a moment.")) }
        let command = request.automation ?? AutomationCommand()
        let visible = projects(in: scope).map(\.id)
        let automationStore = engine.store
        switch request.action {
        case "automation.list":
            let listed = automationStore.automations.filter { visible.contains($0.projectID) }
            return BridgeResponse(ok: true, automations: listed.map(engine.info(of:)))
        case "automation.create":
            let location = location(of: request.directory, scope: scope)
            let projectID = request.projectID ?? request.worktreeID.flatMap { project(containing: $0, scope: scope)?.id } ?? location?.projectID
            let draft = try engine.automation(from: command, prompt: request.text, projectID: projectID, base: nil, createdBy: creator(of: request, scope: scope))
            let added = try await automationStore.committing { try automationStore.add(draft, projects: visible) }
            engine.rearm()
            return BridgeResponse(ok: true, projectID: added.projectID, automationID: added.id, automations: [engine.info(of: added)])
        case "automation.update":
            let current = try engine.find(command.reference, visibleProjects: visible)
            let draft = try engine.automation(from: command, prompt: request.text, projectID: request.projectID, base: current)
            let updated = try await automationStore.committing { try automationStore.update(draft, projects: visible) }
            engine.rearm()
            return BridgeResponse(ok: true, projectID: updated.projectID, automationID: updated.id, automations: [engine.info(of: updated)])
        case "automation.delete":
            let current = try engine.find(command.reference, visibleProjects: visible)
            try await automationStore.committing { try automationStore.remove(current.id) }
            engine.rearm()
            return BridgeResponse(ok: true, message: String(localized: "The automation “\(current.name)” and its history were deleted."), automationID: current.id)
        case "automation.run":
            let current = try engine.find(command.reference, visibleProjects: visible)
            let run = await engine.run(current)
            var response = BridgeResponse(ok: run.outcome != .failed && run.outcome != .skipped, message: run.error, projectID: run.projectID, worktreeID: run.worktreeID,
                                          terminalID: run.terminalID, automationID: current.id, runs: [AutomationRunInfo(run)])
            response.branch = run.branch
            return response
        case "automation.history":
            let current = try engine.find(command.reference, visibleProjects: visible)
            let runs = automationStore.history(of: current.id).suffix(command.limit ?? AutomationCommand.defaultHistoryCount).reversed()
            return BridgeResponse(ok: true, automationID: current.id, runs: runs.map(AutomationRunInfo.init))
        default:
            throw WorkspaceError(message: String(localized: "Unknown command: \(request.action)"))
        }
    }

    private func creator(of request: BridgeRequest, scope: BridgeScope) -> String {
        guard let terminal = scope.context(store.context(for: request.callerTerminalID))?.terminal else { return String(localized: "The heka command line") }
        let agent = store.sessions.runningAgents[terminal.id]?.title
        return agent.map { String(localized: "The heka command line, from the \($0) agent in the terminal “\(terminal.name)”") }
            ?? String(localized: "The heka command line, from the terminal “\(terminal.name)”")
    }

    private func createAgent(_ request: BridgeRequest, in project: Project) async throws -> BridgeResponse {
        guard let agent = request.agent else { throw WorkspaceError(message: String(localized: "Specify the agent: --agent claude, codex, copilot or opencode.")) }
        guard let worktreeID = request.worktreeID ?? project.worktrees.first?.id else {
            throw WorkspaceError(message: String(localized: "Worktree not found. Get its UUID with heka list."))
        }
        if project.environment != HekaEnvironment.mainID, !AgentRuntimes.environmentAgents.contains(agent) {
            throw WorkspaceError(message: String(localized: "\(agent.title) can’t run with the SDK inside an environment yet."))
        }
        _ = try store.sessions.launchAccount(for: agent, in: project.environment)
        guard let runtime = store.sessions.nativeRuntime(for: agent, in: project.environment) else {
            if store.sessions.activeAccount(agent, project.environment) != nil,
               store.sessions.nativeRuntime(for: agent, in: project.environment, accountDirectory: nil) != nil {
                throw WorkspaceError(message: String(localized: "The native runtime of \(agent.title) only runs with the default account. Make it the active account in Settings → Agents → Accounts, or use heka terminal create -- \(agent.rawValue)."))
            }
            throw WorkspaceError(message: String(localized: "The native runtime is off for \(agent.title). Turn it on in Settings → Agents → Native Runtime, or use heka terminal create -- \(agent.rawValue)."))
        }
        let context = try store.addTerminal(projectID: project.id, worktreeID: worktreeID, name: request.name ?? agent.title, select: false)
        do {
            guard let session = store.sessions.session(context.terminal.id) else { throw AgentRuntimeError.exited(nil) }
            try await startNative(session, runtime: runtime, agent: agent, request: request)
        } catch {
            store.closeTerminal(context.terminal.id)
            throw error
        }
        var response = BridgeResponse(ok: true, projectID: context.project.id, worktreeID: context.worktree.id,
                                      terminalID: context.terminal.id, path: context.worktree.path)
        response.agent = .integrated(agent)
        response.sessionID = store.sessions.session(context.terminal.id)?.native?.sessionID
        return response
    }

    private func startNative(_ session: TerminalSession, runtime: any AgentRuntime, agent: ConversationAgent, request: BridgeRequest) async throws {
        var outcome: Result<Void, Error>?
        let skipsPermissions = store.sessions.skipsNativePermissions()
        let start = Task {
            do {
                try await session.startNative(runtime, agent: agent, skippingPermissions: skipsPermissions)
                if let native = session.native {
                    if request.model != nil || request.effort != nil || request.mode != nil { try await Self.awaitOptions(of: native) }
                    try await native.setOptions(model: request.model, effort: request.effort)
                    if let mode = request.mode { try await native.setMode(mode) }
                    if let prompt = request.text, !prompt.isEmpty { try await native.send(prompt) }
                }
                outcome = .success(())
            } catch { outcome = .failure(error) }
        }
        let deadline = ContinuousClock.now + Self.nativeStartTimeout
        while outcome == nil {
            guard ContinuousClock.now < deadline else {
                start.cancel()
                throw WorkspaceError(message: String(localized: "\(agent.title) didn’t start within \(Int(Self.nativeStartTimeout.components.seconds)) seconds."))
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        try outcome?.get()
    }

    private static func awaitOptions(of native: AgentRuntimeSession) async throws {
        let deadline = ContinuousClock.now + nativeOptionsTimeout
        while native.turn.options == nil, native.isLive, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private static let nativeStartTimeout: Duration = .seconds(90)
    private static let nativeOptionsTimeout: Duration = .seconds(15)

    private func deleteWorktree(_ request: BridgeRequest, currentLocation: (projectID: UUID, worktreeID: UUID)?, scope: BridgeScope) async throws -> BridgeResponse {
        guard let worktreeID = request.worktreeID,
              let project = project(containing: worktreeID, scope: scope),
              let worktree = project.worktrees.first(where: { $0.id == worktreeID }) else {
            throw WorkspaceError(message: String(localized: "Worktree not found. Get its UUID with heka list."))
        }
        if let projectID = request.projectID, projectID != project.id {
            throw WorkspaceError(message: String(localized: "This worktree doesn’t belong to the specified project."))
        }
        let closesCaller = scope.context(store.context(for: request.callerTerminalID))?.worktree.id == worktreeID
        if !closesCaller, currentLocation?.worktreeID == worktreeID {
            throw WorkspaceError(message: String(localized: "The current folder belongs to the worktree to delete. Run the command from another folder."))
        }
        let branchRemoval = try request.branchRemoval
        if request.force != true, await hasWorkingAgent(in: worktree, besides: request.callerTerminalID) {
            throw WorkspaceError(message: String(localized: "An agent is working in the worktree “\(worktree.displayName)”. Wait for it with heka terminal wait, or run again with --force to stop it."))
        }
        if request.force != true, try await GitService.hasLocalChanges(at: worktree.path) {
            throw WorkspaceError(message: String(localized: "The worktree “\(worktree.displayName)” has uncommitted changes or untracked files. Run again with --force to erase them."))
        }
        let cleanup: BranchCleanup
        do {
            cleanup = try await store.deleteWorktree(projectID: project.id, worktreeID: worktreeID, branch: branchRemoval) {
                guard closesCaller else { return }
                let message = String(localized: "Everything is checked: this terminal closes now, then the worktree is deleted.")
                await replyBeforeClosingCaller(scope.presented(BridgeResponse(ok: true, message: message, projectID: project.id,
                                                                              worktreeID: worktreeID, path: worktree.path)), to: request.id)
            }
        } catch let error as UnmergedBranchError {
            throw WorkspaceError(message: String(localized: "\(error.localizedDescription) Run again with --force-branch to delete it anyway, or without --delete-branch to keep it."))
        }
        return BridgeResponse(deleting: worktree, of: project.id, cleanup: cleanup)
    }

    private func hasWorkingAgent(in worktree: Worktree, besides callerID: UUID?) async -> Bool {
        await store.sessions.refreshAgents()
        return worktree.terminals.contains { $0.id != callerID && store.sessions.session($0.id)?.agentStatus == .working }
    }

    private func manageGroup(_ request: BridgeRequest, location: (projectID: UUID, worktreeID: UUID)?, scope: BridgeScope) throws -> BridgeResponse {
        let worktreeIDs = request.worktreeIDs ?? []
        let worktreesProject = try worktreeIDs.first.map { try existingProject(containing: $0, scope: scope) }
        let projectID = request.projectID ?? worktreesProject?.id ?? location?.projectID
        let targetProject = projectID.flatMap { id in projects(in: scope).first { $0.id == id } }
        if request.action == "group.create" {
            guard let targetProject else {
                throw WorkspaceError(message: String(localized: "Project not found. Use --project UUID, or run the command from a Heka terminal or from the folder of a project open in Heka."))
            }
            try validateGroupable(worktreeIDs, in: targetProject, scope: scope)
            let name = request.name ?? ""
            if let existing = try scope.workspace(store.state).worktreeGroup(named: name, in: targetProject) {
                guard store.moveWorktrees(worktreeIDs, to: existing.group.id) || worktreeIDs.isEmpty else { throw groupingFailure }
                return BridgeResponse(ok: true, message: String(localized: "The group “\(existing.group.name)” already existed: it was reused."),
                                      projectID: targetProject.id, groupID: existing.group.id)
            }
            guard let groupID = store.addWorktreeGroup(name, projectID: targetProject.id, moving: worktreeIDs) else { throw groupingFailure }
            return BridgeResponse(ok: true, projectID: targetProject.id, groupID: groupID)
        }
        guard let found = try group(request.group ?? "", in: targetProject, scope: scope) else {
            throw WorkspaceError(message: String(localized: "Worktree group not found. Get its UUID with heka list."))
        }
        try validateGroupable(worktreeIDs, in: found.project, scope: scope)
        switch request.action {
        case "group.add":
            guard store.moveWorktrees(worktreeIDs, to: found.group.id) else { throw groupingFailure }
        case "group.remove":
            let outside = worktreeIDs.filter { id in found.project.worktrees.first { $0.id == id }?.groupID != found.group.id }
            guard outside.isEmpty else { throw WorkspaceError(message: String(localized: "This worktree isn’t in the group “\(found.group.name)”.")) }
            guard store.moveWorktrees(worktreeIDs, to: nil) else { throw groupingFailure }
        case "group.delete":
            store.removeWorktreeGroup(found.group.id)
            return BridgeResponse(ok: true, projectID: found.project.id, groupID: found.group.id, removed: true)
        default:
            throw WorkspaceError(message: String(localized: "Unknown command: \(request.action)"))
        }
        return BridgeResponse(ok: true, projectID: found.project.id, groupID: found.group.id)
    }

    private var groupingFailure: WorkspaceError {
        WorkspaceError(message: String(localized: "The worktrees couldn’t be moved. Check them with heka list."))
    }

    private func targetGroup(_ reference: String, in project: Project, scope: BridgeScope) throws -> WorktreeGroup? {
        guard let found = try group(reference, in: project, scope: scope) else { return nil }
        guard found.project.id == project.id else {
            throw WorkspaceError(message: String(localized: "This worktree group belongs to another project."))
        }
        return found.group
    }

    private func place(_ worktreeID: UUID, inGroup reference: String, of projectID: UUID, scope: BridgeScope) -> UUID? {
        guard let project = projects(in: scope).first(where: { $0.id == projectID }),
              let existing = try? targetGroup(reference, in: project, scope: scope) else {
            return UUID(uuidString: reference) == nil ? store.addWorktreeGroup(reference, projectID: projectID, moving: [worktreeID]) : nil
        }
        return store.moveWorktrees([worktreeID], to: existing.id) ? existing.id : nil
    }

    private func group(_ reference: String, in project: Project?, scope: BridgeScope) throws -> (project: Project, group: WorktreeGroup)? {
        try scope.workspace(store.state).worktreeGroup(reference, in: project)
    }

    private func existingProject(containing worktreeID: UUID, scope: BridgeScope) throws -> Project {
        guard let project = project(containing: worktreeID, scope: scope) else {
            throw WorkspaceError(message: String(localized: "Worktree not found. Get its UUID with heka list."))
        }
        return project
    }

    private func validateGroupable(_ worktreeIDs: [UUID], in project: Project, scope: BridgeScope) throws {
        for id in worktreeIDs {
            guard try existingProject(containing: id, scope: scope).id == project.id,
                  let worktree = project.worktrees.first(where: { $0.id == id }) else {
                throw WorkspaceError(message: String(localized: "This worktree doesn’t belong to the group’s project."))
            }
            guard !worktree.isPrimary else { throw WorkspaceError(message: String(localized: "A project’s main folder can’t be grouped.")) }
        }
    }

    private static func leavesWorkspaceUnchanged(_ action: String) -> Bool {
        ["list", "terminal.send", "terminal.read", "terminal.wait", "browser.list", "browser.reload", "browser.read", "browser.screenshot", "browser.eval"].contains(action) || CoordinationCommand.actions.contains(action) || action.hasPrefix("debug.") || (action.hasPrefix("automation.") && action != "automation.run")
    }

    private func sendInput(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        let id = try existingTerminal(request.terminalID, scope: scope)
        guard let context = store.startableContext(for: id) else { throw WorkspaceError(message: String(localized: "This worktree is being deleted.")) }
        let session = store.sessions.start(context)
        if let keys = request.keys {
            try await session.press(keys.compactMap(TerminalKey.init(name:)), from: .remote)
        } else {
            try await session.type(request.text ?? "", submitting: request.pressesEnter == true, from: .remote)
        }
        return await state(of: id)
    }

    private func readOutput(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        let id = try existingTerminal(request.terminalID, scope: scope)
        var response = await state(of: id)
        let session = store.sessions.session(id)
        guard request.reply == true || request.messages != nil else {
            response.output = session?.recentLines(request.lines ?? TerminalWait.defaultLines) ?? ""
            return response
        }
        guard let session else { throw WorkspaceError(message: String(localized: "This terminal isn’t running.")) }
        if !scope.isHost, let transcript = session.agent?.transcriptPath, scope.pathMap.confinedHostPath(transcript) == nil {
            throw WorkspaceError(message: String(localized: "No agent conversation found in this terminal. Read its screen instead, without --reply or --messages."))
        }
        let conversation = try await session.conversation()
        if let count = request.messages {
            response.messages = Array(conversation.suffix(count))
        } else {
            response.output = Self.reply(in: conversation)
        }
        return response
    }

    private static func reply(in conversation: [SessionMessage]) -> String {
        let start = conversation.lastIndex { $0.kind == .input }.map { $0 + 1 } ?? conversation.startIndex
        return conversation[start...].filter { $0.kind == .assistant }.map(\.text).joined(separator: "\n\n")
    }

    private func closeTerminal(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        let id = try existingTerminal(request.terminalID, scope: scope)
        guard store.startableContext(for: id) != nil else { throw WorkspaceError(message: String(localized: "This worktree is being deleted.")) }
        var response = await state(of: id)
        let closesCaller = id == request.callerTerminalID
        if !closesCaller, request.force != true, response.status == AgentStatus.working.identifier {
            throw WorkspaceError(message: String(localized: "The agent in this terminal is working. Wait for it with heka terminal wait, or run again with --force to stop it."))
        }
        if let title = store.dirtyPaneTitles(losing: id).first {
            throw WorkspaceError(message: String(localized: "The pane “\(title)” beside this terminal has unsaved changes. Save or close it in Heka first."))
        }
        response.running = false
        response.removed = true
        if closesCaller { await replyBeforeClosingCaller(scope.presented(response), to: request.id) }
        store.closeTerminal(id)
        return response
    }

    private func waitForTerminal(_ request: BridgeRequest, scope: BridgeScope) async throws -> BridgeResponse {
        let id = try existingTerminal(request.terminalID, scope: scope)
        let timeout = request.timeoutSeconds ?? TerminalWait.defaultTimeout
        if request.waitsForExit != true, store.sessions.session(id)?.isNative == true {
            return try await waitForNativeTurn(of: id, idle: request.idleSeconds ?? 0, timeout: timeout, caller: request.callerProcessID)
        }
        let idle = request.waitsForExit == true ? nil : request.idleSeconds ?? TerminalWait.defaultIdle
        let start = Date.now
        while let session = store.sessions.session(id), !session.hasExited, Self.isRunning(request.callerProcessID) {
            if let idle, Date.now.timeIntervalSince(max(session.lastOutput, start)) >= idle { break }
            guard Date.now.timeIntervalSince(start) < timeout else {
                var response = await state(of: id)
                response.ok = false
                response.message = idle == nil
                    ? String(localized: "The terminal’s command is still running after \(Int(timeout)) seconds.")
                    : String(localized: "The terminal is still printing output after \(Int(timeout)) seconds.")
                return response
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        return await state(of: id)
    }

    private func waitForNativeTurn(of id: UUID, idle: Double, timeout: Double, caller: Int32?) async throws -> BridgeResponse {
        let start = Date.now
        while let session = store.sessions.session(id), let native = session.native, !session.hasExited, Self.isRunning(caller),
              !native.isSettled(quietFor: idle, since: start) {
            guard Date.now.timeIntervalSince(start) < timeout else {
                var response = await state(of: id)
                response.ok = false
                response.message = String(localized: "The agent is still working after \(Int(timeout)) seconds.")
                return response
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        return await state(of: id)
    }

    private func existingTerminal(_ id: UUID?, scope: BridgeScope) throws -> UUID {
        guard let id, let context = scope.context(store.context(for: id)), !context.isFloating else {
            throw WorkspaceError(message: String(localized: "Terminal not found. Get its UUID with heka list."))
        }
        return id
    }

    private func state(of id: UUID) async -> BridgeResponse {
        await store.sessions.refreshAgents()
        let context = store.context(for: id)
        let session = store.sessions.session(id)
        var response = BridgeResponse(ok: true, projectID: context?.project.id, worktreeID: context?.worktree.id, terminalID: id,
                                      path: context?.worktree.path, running: session.map { !$0.hasExited } ?? false,
                                      exitCode: session?.exitCode, agent: session?.terminalAgent, status: session?.agentStatus?.identifier)
        if let native = session?.native { response.describe(native.transcript) }
        return response
    }

    func installContainerClient(for environmentID: UUID) {
        let mailbox = EnvironmentDisk.mailbox(for: environmentID)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mailbox.path, isDirectory: &isFolder), isFolder.boolValue else { return }
        do { try ContainerClient.install(in: mailbox) } catch { store.errorMessage = String(localized: "Couldn’t install the heka command in the environment: \(error.localizedDescription)") }
        if skillInstalledIn.insert(environmentID).inserted {
            try? AgentSkillInstaller.installInEnvironmentHome(EnvironmentDisk.home(for: environmentID))
        }
        guard environmentWatchers[environmentID] == nil else { return }
        environmentWatchers[environmentID] = try? FileSystemWatcher(mailbox, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.drainEnvironment(environmentID) }
        }
    }

    private func startEnvironmentSupport() {
        syncEnvironments()
        environmentPolling = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                let isIdle = self?.environmentWatchers.isEmpty ?? true
                try? await Task.sleep(for: isIdle ? .seconds(5) : .milliseconds(500))
                guard let self else { return }
                ticks += 1
                if isIdle || ticks % 4 == 0 { self.syncEnvironments() }
                for id in self.environmentWatchers.keys { self.drainEnvironment(id) }
            }
        }
    }

    private func syncEnvironments() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: EnvironmentDisk.environmentsDirectory, includingPropertiesForKeys: nil)) ?? []
        let ids = Set(folders.compactMap { UUID(uuidString: $0.lastPathComponent) }.filter { $0 != HekaEnvironment.mainID })
        for id in ids { installContainerClient(for: id) }
        for id in environmentWatchers.keys where !ids.contains(id) {
            environmentWatchers.removeValue(forKey: id)?.cancel()
            skillInstalledIn.remove(id)
        }
    }

    private func drainEnvironment(_ environmentID: UUID) {
        guard scanningEnvironments.insert(environmentID).inserted else { return }
        let mailbox = EnvironmentDisk.mailbox(for: environmentID)
        let active = active
        Task {
            let pending = await ContainerMailbox.drain(mailbox, keeping: active)
            scanningEnvironments.remove(environmentID)
            start(pending, in: environmentID)
        }
    }

    private func start(_ pending: [ContainerMailbox.Pending], in environmentID: UUID) {
        var available = Self.concurrentRequestLimit - environmentOfRequest.values.filter { $0 == environmentID }.count
        for request in finishedContainerRequests.unfinished(pending, in: environmentID) where available > 0 && active.insert(request.id).inserted {
            available -= 1
            environmentOfRequest[request.id] = environmentID
            Task { await processContainer(request, environmentID: environmentID) }
        }
    }

    private func processContainer(_ pending: ContainerMailbox.Pending, environmentID: UUID) async {
        let id = pending.id
        let mailbox = EnvironmentDisk.mailbox(for: environmentID)
        defer {
            active.remove(id)
            environmentOfRequest.removeValue(forKey: id)
            formatOfRequest.removeValue(forKey: id)
            finishedContainerRequests.insert(id, in: environmentID)
            try? FileManager.default.removeItem(at: pending.file)
        }
        var output = ""
        var exitCode: Int32 = 1
        do {
            let container = try await BridgeMailbox.containerRequest(at: pending.file)
            let scope = containerScope(for: environmentID)
            switch container.outcome(id: id, scope: scope) {
            case .output(let text, let code):
                (output, exitCode) = (text, code)
            case .request(let request, let format):
                formatOfRequest[id] = format
                ContainerMailbox.accept(id, timeout: request.responseTimeout, in: mailbox)
                try request.validate()
                let response = try await reply(to: request, scope: scope)
                (output, exitCode) = (try Self.output(of: response, as: format), response.ok ? 0 : 1)
            }
        } catch {
            guard !ContainerMailbox.isMissing(pending.file) else { return }
            (output, exitCode) = (AgentCLI.failureOutput(error.localizedDescription) + "\n", 1)
        }
        guard delivered.remove(id) == nil else { return }
        do { try ContainerMailbox.reply(output, exitCode: exitCode, to: id, in: mailbox) }
        catch { store.errorMessage = String(localized: "Couldn’t reply to heka: \(error.localizedDescription)") }
    }

    private func hostScope(for terminalID: UUID?, workspace: UUID?) -> BridgeScope {
        guard let context = store.context(for: terminalID) else {
            guard let workspace, workspace != HekaEnvironment.mainID, store.executionID(of: workspace) == HekaEnvironment.mainID else { return .host }
            return .workspace(workspace)
        }
        guard context.environmentID == HekaEnvironment.mainID else { return .host }
        return .workspace(context.workspaceID)
    }

    private func containerScope(for environmentID: UUID) -> BridgeScope {
        let pathMap = store.routing.target(for: environmentID)?.pathMap
            ?? EnvironmentPathMap(hostHome: EnvironmentDisk.home(for: environmentID).path)
        return BridgeScope(environmentID: environmentID, pathMap: pathMap)
    }

    private static func installLauncher(at url: URL) throws {
        let executable = Bundle.main.executableURL!.path.replacingOccurrences(of: "'", with: "'\\''")
        try "#!/bin/sh\nexec '\(executable)' --cli \"$@\"\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func resolvingContext(of request: BridgeRequest, location: (projectID: UUID, worktreeID: UUID)?, scope: BridgeScope) -> BridgeRequest {
        guard request.projectID == nil else { return request }
        var request = request
        if let worktreeID = request.worktreeID {
            request.projectID = project(containing: worktreeID, scope: scope)?.id
        } else if let location {
            request.projectID = location.projectID
            request.worktreeID = location.worktreeID
        }
        return request
    }

    func location(of directory: String?, scope: BridgeScope) -> (projectID: UUID, worktreeID: UUID)? {
        directory.flatMap { scope.workspace(store.state).location(containing: WorkspacePath.canonical(URL(fileURLWithPath: $0))) }
    }

    func projects(in scope: BridgeScope) -> [Project] {
        scope.projects(in: store.projects)
    }

    func project(containing worktreeID: UUID, scope: BridgeScope) -> Project? {
        projects(in: scope).first { $0.worktrees.contains { $0.id == worktreeID } }
    }
}

private extension BridgeResponse {
    mutating func describe(_ transcript: AgentRuntimeTranscript) {
        native = true
        turn = transcript.state.rawValue
        status = transcript.turn.status.identifier
        panel = transcript.panel?.title
        switch transcript.wait {
        case .running: break
        case .awaitingApproval(let pending): approval = pending.title
        case .finished(let ended, let error):
            outcome = ended?.rawValue
            turnError = error
        }
    }
}

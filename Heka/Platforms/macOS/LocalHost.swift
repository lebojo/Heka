import Foundation
import Network
import Observation
import SystemConfiguration

@MainActor @Observable final class LocalHost {
    private struct StreamedSession {
        var identity: UUID?
        var chat: Bool?
        var screen: TerminalScreen?
        var messages: [SessionMessage] = []
        var source: SessionChatSource?
        var options: AgentOptions?
        var turn: AgentTurn?
        var prompt: TerminalPrompt?
        var revision = -1
        var hasExited: Bool?
    }

    var enabled = UserDefaults.standard.bool(forKey: "localHost.enabled") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "localHost.enabled")
            restart()
        }
    }
    private(set) var pairingCode = ""
    private(set) var pairingStorageError: String?
    private(set) var status = String(localized: "Mobile Control off")
    private(set) var addresses: [String] = []
    private(set) var relayServer = UserDefaults.standard.string(forKey: "localHost.relayServer") ?? ""
    private(set) var relayPassword = ""
    let sleepPreventer = SleepPreventer()
    let relay = RelayClient()
    @ObservationIgnored private let identifier = LocalHost.deviceIdentifier()
    @ObservationIgnored private let pairingStore: any PairingCodeStore
    @ObservationIgnored private let relayPasswordStore: any PairingCodeStore
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private let name = SCDynamicStoreCopyComputerName(nil, nil) as String? ?? "Mac"
    @ObservationIgnored private var pairingKey: PairingKey?
    @ObservationIgnored private var pairingUpdate: Task<PairingKey, Error>?
    @ObservationIgnored private weak var store: WorkspaceStore?
    @ObservationIgnored private var settings: SettingsStore?
    @ObservationIgnored private weak var environments: EnvironmentStore?
    @ObservationIgnored private var installedAgents: InstalledAgents?
    @ObservationIgnored private var repositoryActions: RemoteRepositoryActions?
    @ObservationIgnored private let actionLedger = RemoteActionLedger()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var listenerStart: Task<Void, Never>?
    @ObservationIgnored private var listenerRetry: Task<Void, Never>?
    @ObservationIgnored private var jobs: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var connections: [UUID: (connection: NWConnection, peer: String, isPaired: Bool)] = [:]
    @ObservationIgnored private let pathMonitor = NWPathMonitor()

    private static let maximumConnections = 32
    private static let maximumUnpairedConnections = 64
    private static let maximumConnectionsPerPeer = 16
    nonisolated private static let maximumListedEntries = 10_000
    private static let incompatibleVersions = String(localized: "Incompatible versions. Update Heka on the Mac and on this device.")

    init(pairingStore: any PairingCodeStore = PairingCodeStores.make(account: "localHost.pairingCode"),
         relayPasswordStore: any PairingCodeStore = PairingCodeStores.make(account: "localHost.relayPassword")) {
        self.pairingStore = pairingStore
        self.relayPasswordStore = relayPasswordStore
    }

    var invitation: PairingInvitation? {
        guard enabled, !pairingCode.isEmpty, !addresses.isEmpty || relayAccess != nil else { return nil }
        return PairingInvitation(hostID: identifier, name: name, addresses: addresses, code: pairingCode, relay: relayAccess)
    }

    var relayAccess: RelayAccess? {
        guard let server = RelayServer(relayServer), let password = try? RelayPreamble.validated(relayPassword) else { return nil }
        return RelayAccess(server: server, password: password)
    }

    func configureRelay(server: String, password: String) async throws {
        guard let relayServer = RelayServer(server) else {
            throw RemoteError(message: String(localized: "Enter the relay address, for example relay.example.com or 203.0.113.7:7443."))
        }
        let password = try RelayPreamble.validated(password)
        let passwords = relayPasswordStore
        try await Task.detached { try passwords.save(password) }.value
        UserDefaults.standard.set(relayServer.address, forKey: "localHost.relayServer")
        self.relayServer = relayServer.address
        relayPassword = password
        refreshRelay()
    }

    func removeRelay() async throws {
        let passwords = relayPasswordStore
        try await Task.detached { try passwords.delete() }.value
        UserDefaults.standard.removeObject(forKey: "localHost.relayServer")
        relayServer = ""
        relayPassword = ""
        refreshRelay()
    }

    private func loadRelayPassword() async {
        guard !relayServer.isEmpty else { return }
        let passwords = relayPasswordStore
        guard let password = try? await Task.detached(operation: { try passwords.load() }).value else { return }
        relayPassword = password
        refreshRelay()
    }

    private func refreshRelay() {
        relay.run(isListening ? relayAccess?.route(to: identifier) : nil)
    }

    func configure(store: WorkspaceStore, settings: SettingsStore, installedAgents: InstalledAgents, environments: EnvironmentStore,
                   gitActionQueues: GitActionQueues) {
        guard self.store == nil else { return }
        self.store = store
        self.environments = environments
        self.settings = settings
        self.installedAgents = installedAgents
        repositoryActions = RemoteRepositoryActions(store: store, settings: settings, installedAgents: installedAgents, queues: gitActionQueues)
        sleepPreventer.configure(settings: settings)
        pathMonitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshAddresses() }
        }
        pathMonitor.start(queue: .main)
        restart()
        Task { await loadRelayPassword() }
    }

    private func refreshAddresses() {
        guard enabled, store != nil else { return }
        let current = Self.localAddresses()
        if addresses != current { addresses = current }
    }

    func renewPairingCode() {
        Task {
            do {
                try await storeNewPairingCode()
                restart()
            } catch { pairingStorageError = error.localizedDescription }
        }
    }

    private func loadPairingKey() async throws -> PairingKey {
        if let pairingKey { return pairingKey }
        let codes = pairingStore
        let stored: String?
        do { stored = try await Task.detached(operation: { try codes.load() }).value }
        catch { throw storageFailure(error.localizedDescription) }
        guard let code = stored else {
            do {
                if let pairingUpdate { return try await pairingUpdate.value }
                return try await storeNewPairingCode()
            }
            catch { throw storageFailure(error.localizedDescription) }
        }
        guard let key = try? await PairingKey.derive(from: code) else {
            throw storageFailure(String(localized: "The saved pairing code is unreadable. Generate a new code to pair your devices again."))
        }
        if let pairingKey { return pairingKey }
        pairingCode = code
        pairingKey = key
        pairingStorageError = nil
        return key
    }

    private func storageFailure(_ message: String) -> RemoteError {
        pairingStorageError = message
        return RemoteError(message: message, isPermanent: true)
    }

    @discardableResult private func storeNewPairingCode() async throws -> PairingKey {
        let previous = pairingUpdate
        let codes = pairingStore
        let update = Task { [weak self] in
            _ = await previous?.result
            let code = RemotePairing.newCode()
            let key = try await PairingKey.derive(from: code)
            try await Task.detached { try codes.save(code) }.value
            self?.pairingCode = code
            self?.pairingKey = key
            self?.pairingStorageError = nil
            return key
        }
        pairingUpdate = update
        defer { if pairingUpdate == update { pairingUpdate = nil } }
        return try await update.value
    }

    func stop() {
        listenerStart?.cancel()
        listenerStart = nil
        listenerRetry?.cancel()
        listenerRetry = nil
        listener?.cancel()
        listener = nil
        isListening = false
        relay.stop()
        for job in jobs.values { job.cancel() }
        for entry in connections.values { entry.connection.cancel() }
        jobs.removeAll()
        connections.removeAll()
        sleepPreventer.release()
    }

    private func refreshSleepPrevention() {
        sleepPreventer.update(isConnected: connections.values.contains(where: \.isPaired))
    }

    private func restart() {
        stop()
        guard enabled, store != nil else { status = String(localized: "Mobile Control off"); return }
        addresses = Self.localAddresses()
        status = String(localized: "Starting…")
        listenerStart = Task { [weak self] in
            guard let self else { return }
            do {
                let key = try await loadPairingKey()
                guard !Task.isCancelled else { return }
                try listen(with: key)
            } catch {
                guard !Task.isCancelled else { return }
                guard (error as? RemoteError)?.isPermanent != true else { status = error.localizedDescription; return }
                status = String(localized: "\(error.localizedDescription) Retrying in 5 seconds…")
                retryListener()
            }
        }
    }

    private func listen(with key: PairingKey) throws {
        let parameters = RemoteChannel.parameters(key: key)
        parameters.allowLocalEndpointReuse = true
        #if DEBUG
        let isolatedFixtureListensOnLoopbackOnly = ProcessInfo.processInfo.environment["HEKA_STATE_DIRECTORY"] != nil
        if isolatedFixtureListensOnLoopbackOnly {
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: RemoteProtocol.port)!)
        }
        #endif
        let listener = try parameters.requiredLocalEndpoint == nil
            ? NWListener(using: parameters, on: NWEndpoint.Port(rawValue: RemoteProtocol.port)!)
            : NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor [weak self, weak listener] in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.status = String(localized: "Ready to accept a connection")
                    self.isListening = true
                    self.refreshRelay()
                case .failed(let error):
                    self.stop()
                    self.status = String(localized: "\(error.localizedDescription) Retrying in 5 seconds…")
                    self.retryListener()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self, weak listener] connection in
            Task { @MainActor [weak self, weak listener] in
                guard let self, let listener, self.listener === listener, self.enabled else {
                    connection.cancel()
                    return
                }
                self.accept(connection)
            }
        }
        listener.start(queue: .main)
    }

    private func retryListener() {
        listenerRetry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            self?.restart()
        }
    }

    private func accept(_ connection: NWConnection) {
        guard case .hostPort(let host, _) = connection.endpoint, (try? RemoteProtocol.host(String(describing: host))) != nil,
              connections.values.count(where: \.isPaired) < Self.maximumConnections,
              connections.values.count(where: { !$0.isPaired }) < Self.maximumUnpairedConnections,
              Self.isRelayed(host) || connections.values.count(where: { $0.peer == String(describing: host) }) < Self.maximumConnectionsPerPeer else {
            connection.cancel()
            return
        }
        let id = UUID()
        connections[id] = (connection, String(describing: host), false)
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                Task { @MainActor [weak self] in
                    self?.connections[id] = nil
                    self?.jobs[id]?.cancel()
                }
            default: break
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        jobs[id] = Task { [weak self] in
            guard let self else { connection.cancel(); return }
            defer {
                connection.cancel()
                self.connections[id] = nil
                self.jobs[id] = nil
                self.refreshSleepPrevention()
            }
            do {
                let request: RemoteRequest
                do { request = try await self.readRequest(connection) }
                catch is DecodingError {
                    try await RemoteChannel.send(RemoteRejection(Self.incompatibleVersions), on: connection)
                    return
                }
                guard self.admitPaired(id) else { return }
                if case .watch(let version, let terminal, let prefersChat, let environment) = request {
                    try await self.watch(connection, id: id, version: version, terminal: terminal, prefersChat: prefersChat, environment: environment)
                } else {
                    RemoteChannel.cancelWhenPeerCloses(connection)
                    let reply: RemoteReply
                    let scoped = request.unscoped
                    do { reply = try await self.handle(scoped.request, in: self.resolvedEnvironment(scoped.environment)) }
                    catch { reply = RemoteReply(error: error.localizedDescription) }
                    try await RemoteChannel.push(reply, on: connection)
                }
            } catch {}
        }
    }

    private func admitPaired(_ id: UUID) -> Bool {
        guard connections[id] != nil, connections.values.count(where: \.isPaired) < Self.maximumConnections else { return false }
        connections[id]?.isPaired = true
        sleepPreventer.recordActivity()
        refreshSleepPrevention()
        return true
    }

    private func readRequest(_ connection: NWConnection) async throws -> RemoteRequest {
        try await RemoteChannel.withTimeout(on: connection, failure: CancellationError()) {
            try await RemoteChannel.receive(on: connection)
        }
    }

    private func watch(_ connection: NWConnection, id: UUID, version: Int, terminal: UUID?, prefersChat: Bool, environment: UUID?) async throws {
        guard let store else { return }
        guard version == RemoteProtocol.version else {
            try await RemoteChannel.send(RemoteEvent.failure(Self.incompatibleVersions), on: connection)
            return
        }
        let environmentID = resolvedEnvironment(environment)
        Task { await installedAgents?.refresh() }
        let agentWatch = Task { await store.sessions.watchAgents() }
        defer { agentWatch.cancel() }
        let notifications = Task { await notifyInspectorChanges(on: connection, terminal: terminal) }
        defer { notifications.cancel() }
        var previousAgents: [ConversationAgent]?
        var previousActivity: SidebarActivity?
        var previousLaunch: AgentLaunch?
        var previousWorkspace: Workspace?
        var previousEnvironments: [EnvironmentSummary]?
        var streamed = StreamedSession()
        var watchedChat: TerminalSession?
        defer { watchedChat?.releaseChat() }
        let viewer = UUID()
        defer { if let terminal { store.sessions.releaseGrid(of: terminal, viewer: viewer) } }
        let streamsChat = { (session: TerminalSession?) in prefersChat && session?.hasChatAgent == true }
        let (changes, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let inputTask = Task {
            defer { continuation.finish() }
            do {
                while !Task.isCancelled {
                    let request: RemoteRequest = try await RemoteChannel.receive(on: connection)
                    guard !Task.isCancelled else { return }
                    sleepPreventer.recordActivity()
                    switch request {
                    case .streamInput(let requestID, let terminalID, let data, let message) where terminalID == terminal:
                        let failure: String?
                        do {
                            _ = try await handle(.input(id: terminalID, data: data, message: message), in: environmentID)
                            store.sessions.receiveRemoteInput(data, for: terminalID, viewer: viewer)
                            failure = nil
                        } catch { failure = error.localizedDescription }
                        try await RemoteChannel.push(RemoteEvent.inputResult(request: requestID, error: failure), on: connection)
                    case .resizeTerminal(let terminalID, let size) where terminalID == terminal:
                        guard isWritable, !streamsChat(store.sessions.session(terminalID)) else { continue }
                        store.sessions.requestGrid(size, for: terminalID, viewer: viewer)
                    default: return
                    }
                }
            } catch {}
        }
        continuation.yield(())
        defer { continuation.finish(); inputTask.cancel() }
        for await _ in changes {
            try Task.checkCancellation()
            withObservationTracking {
                _ = store.folders
                _ = store.projects
                _ = environments?.summaries
                let session = terminal.flatMap { store.sessions.session($0) }
                if session == nil { _ = terminal.flatMap { store.startableContext(for: $0) } }
                if streamsChat(session) {
                    _ = session?.transcript.messages
                    _ = session?.transcript.source
                    _ = session?.transcript.options
                    _ = session?.transcript.turn
                    _ = session?.terminalPrompt
                } else {
                    _ = session?.outputRevision
                }
                _ = session?.hasExited
                _ = session?.agent
                _ = session?.native
                _ = installedAgents?.host
                _ = settings?.agentLaunch
                _ = store.sidebarActivity
            } onChange: { continuation.yield(()) }
            try await Task.sleep(for: .milliseconds(100))
            sleepPreventer.recordActivity()
            let summaries = environments?.summaries ?? [EnvironmentSummary(workspace: .main, in: .main, state: .running)]
            if previousEnvironments != summaries {
                try await RemoteChannel.push(RemoteEvent.environments(summaries, active: environmentID), on: connection)
                previousEnvironments = summaries
            }
            let workspace = scopedWorkspace(in: environmentID)
            if previousWorkspace != workspace {
                try await RemoteChannel.push(RemoteEvent.workspace(workspace), on: connection)
                previousWorkspace = workspace
            }
            let agents = installedAgents?.host.agents ?? []
            if previousAgents != agents {
                try await RemoteChannel.push(RemoteEvent.installedAgents(agents), on: connection)
                previousAgents = agents
            }
            let activity = store.sidebarActivity
            if previousActivity != activity {
                try await RemoteChannel.push(RemoteEvent.activity(activity), on: connection)
                previousActivity = activity
            }
            let launch = settings?.agentLaunch ?? AgentLaunch()
            if previousLaunch != launch {
                try await RemoteChannel.push(RemoteEvent.agentLaunch(launch), on: connection)
                previousLaunch = launch
            }
            if let terminal, store.context(for: terminal) == nil || !isVisible(terminal, in: environmentID) {
                try await RemoteChannel.push(RemoteEvent.terminalClosed, on: connection)
                return
            }
            if let terminal, store.sessions.session(terminal) == nil { store.startSession(for: terminal) }
            let session = terminal.flatMap { store.sessions.session($0) }
            let chat = streamsChat(session)
            if streamed.identity != session?.identity || streamed.chat != chat {
                watchedChat?.releaseChat()
                watchedChat = chat ? session : nil
                watchedChat?.acquireChat()
                if chat, let terminal { store.sessions.releaseGrid(of: terminal, viewer: viewer) }
                streamed = StreamedSession(identity: session?.identity, chat: chat)
                continuation.yield(())
            }
            guard let session else { continue }
            let exitChanged = streamed.hasExited != session.hasExited
            let changed = chat
                ? exitChanged || streamed.messages != session.transcript.messages || streamed.source != session.transcript.source
                    || streamed.options != session.transcript.options || streamed.turn != session.transcript.turn
                    || streamed.prompt != session.terminalPrompt
                : exitChanged || streamed.revision != session.outputRevision
            streamed.revision = session.outputRevision
            if changed {
                let screen = chat ? nil : session.screen()
                var snapshot = session.snapshot(previousMessages: streamed.messages, chat: chat, screen: screen, previousScreen: streamed.screen)
                snapshot.isReadOnly = !isWritable
                snapshot.capabilities = .advertised(isWritable: isWritable)
                let messages = session.transcript.messages
                let source = session.transcript.source
                let options = session.transcript.options
                let turn = session.transcript.turn
                try await RemoteChannel.push(RemoteEvent.terminal(snapshot), on: connection)
                streamed.screen = screen
                streamed.hasExited = snapshot.hasExited
                if chat {
                    streamed.messages = messages
                    streamed.source = source
                    streamed.options = options
                    streamed.turn = turn
                    streamed.prompt = snapshot.terminalPrompt
                }
            }
        }
    }

    private func notifyInspectorChanges(on connection: NWConnection, terminal: UUID?) async {
        guard let path = terminal.flatMap({ store?.context(for: $0) })?.worktree.path else { return }
        let repository = await FileEvents.repositoryChanges(at: path)
        let conversations = FileEvents.changes(in: ConversationIndex.watchedDirectories, latency: .seconds(1), every: .seconds(15))
        await withTaskGroup { group in
            group.addTask {
                for await _ in repository.dropFirst() { try? await RemoteChannel.push(RemoteEvent.repositoryChanged, on: connection) }
            }
            group.addTask {
                for await _ in conversations.dropFirst() { try? await RemoteChannel.push(RemoteEvent.conversationsChanged, on: connection) }
            }
        }
    }

    private func handle(_ request: RemoteRequest, in environmentID: UUID) async throws -> RemoteReply {
        guard let store else { throw RemoteError(message: String(localized: "The Mac isn’t ready.")) }
        try requireVisible(request, in: environmentID)
        if request.changesTheMac { try requireWritable() }
        switch request {
        case .watch, .streamInput, .resizeTerminal, .scoped: throw RemoteError(message: String(localized: "Invalid request."))
        case .workspace(let version, let environment):
            guard version == RemoteProtocol.version else { throw RemoteError(message: Self.incompatibleVersions) }
            return try .success(scopedWorkspace(in: resolvedEnvironment(environment)))
        case .input(let id, let data, let message):
            try requireWritable()
            guard data.count <= 65_536, (message?.utf8.count ?? 0) <= 65_536 else { throw RemoteError(message: String(localized: "Message too long.")) }
            try await startedSession(id).send(data, message: message, from: .remote)
            return try .success(true)
        case .newTerminal(let project, let worktree, let opensShell):
            try requireWritable()
            let launch = settings?.agentLaunch ?? AgentLaunch()
            let runtime = opensShell == true ? nil : store.nativeRuntime(for: launch, on: .newTerminal, projectID: project)
            let id = try store.addTerminal(projectID: project, worktreeID: worktree,
                                           command: opensShell == true || runtime != nil ? [] : launch.command(on: .newTerminal), select: false)
            store.startNative(runtime, launch: launch, in: id)
            return try .success(id.terminal.id)
        case .children(let id, let path):
            let entries = try await InspectorService.children(at: validatedURL(path, terminal: id))
            return try await Self.reply(fitting: entries, limit: Self.maximumListedEntries) { ExplorerListing(entries: $0, omitted: $1) }
        case .text(let id, let path):
            return try await .success(InspectorService.textFile(validatedURL(path, terminal: id)))
        case .git(let id):
            let local = try await InspectorService.localGit(at: context(id).worktree.path)
            return try await Self.reply(fitting: local.changes, local.limited(to:omitting:))
        case .github(let id):
            let local = try await InspectorService.localGit(at: context(id).worktree.path, changesIn: [])
            return try await Self.reply(fitting: InspectorService.remote(for: local))
        case .diff(let id, let change, let kinds):
            let local = try await InspectorService.localGit(at: context(id).worktree.path,
                                                            changesIn: change.paths)
            guard let actual = local.changes.first(where: { $0.path == change.path }) else { throw RemoteError(message: String(localized: "The file no longer has changes.")) }
            _ = try validatedURL(URL(fileURLWithPath: local.root).appendingPathComponent(actual.path).path, within: local.root)
            let sections = Set(kinds ?? [.staged, .unstaged]).intersection([.staged, .unstaged])
            return try await .success(RemoteDiff(InspectorService.diff(actual, at: local.root, including: sections)))
        case .branches(let id):
            return try await .success(InspectorService.branches(at: InspectorService.root(at: context(id).worktree.path)))
        case .comparison(let id, let base):
            let root = try await comparableRoot(terminal: id, base: base)
            let comparison = try await InspectorService.comparison(with: base, at: root)
            return try await Self.reply(fitting: comparison.changes) {
                BranchComparison(base: base, commits: comparison.commits, changes: $0, omittedChanges: comparison.omittedChanges + $1)
            }
        case .comparisonDiff(let id, let base, let change):
            let root = try await comparableRoot(terminal: id, base: base)
            guard let actual = try await InspectorService.comparedChange(change, with: base, at: root) else {
                throw RemoteError(message: String(localized: "The file no longer differs from this branch."))
            }
            _ = try validatedURL(URL(fileURLWithPath: root).appendingPathComponent(actual.path).path, within: root)
            return try await .success(RemoteDiff(InspectorService.comparisonDiff(resolved: actual, base: base, at: root)))
        case .conversations(let id, let fresh):
            let path = try context(id).worktree.path
            let found = await ConversationIndex.load(at: path, fresh: fresh)
            return try .success(store.sessions.markingNativeSessions(found))
        case .launchAgent(let id, let agent):
            try requireWritable()
            let session = try startedSession(id)
            try await session.launch(agent, skippingPermissions: settings?.agentLaunch.skipsPermissions ?? false, from: .remote)
            return try .success(true)
        case .sendMessage(let id, let text):
            try requireWritable()
            guard text.utf8.count <= 65_536 else { throw RemoteError(message: String(localized: "Message too long.")) }
            try await nativeSession(id).send(Data((text + "\r").utf8), message: text, from: .remote)
            return try .success(true)
        case .interrupt(let id):
            try requireWritable()
            try await startedSession(id).interrupt(from: .remote)
            return try .success(true)
        case .respondApproval(let id, let approval, let response):
            try requireWritable()
            try await nativeSession(id).respond(to: approval, with: response)
            return try .success(true)
        case .setAgentOptions(let id, let model, let effort):
            try requireWritable()
            guard (model?.utf8.count ?? 0) <= 256, (effort?.utf8.count ?? 0) <= 64 else { throw RemoteError(message: String(localized: "Invalid request.")) }
            try await nativeSession(id).setAgentOptions(model: model, effort: effort)
            return try .success(true)
        case .setAgentMode(let id, let mode):
            try requireWritable()
            guard mode.utf8.count <= 256 else { throw RemoteError(message: String(localized: "Invalid request.")) }
            try await nativeSession(id).setAgentMode(mode)
            return try .success(true)
        case .performPanel(let id, let request):
            try requireWritable()
            guard Self.isValid(request) else { throw RemoteError(message: String(localized: "Invalid request.")) }
            try await nativeSession(id).performPanel(request)
            return try .success(true)
        case .closePanel(let id, let panel):
            try requireWritable()
            try nativeSession(id).closePanel(panel)
            return try .success(true)
        case .resume(let id, let conversation):
            try requireWritable()
            let context = try context(id)
            let available = await ConversationIndex.load(at: context.worktree.path, fresh: true)
            guard let actual = available.first(where: { $0.id == conversation.id }), !actual.isRunning else {
                throw RemoteError(message: String(localized: "This conversation is no longer available or is already open."))
            }
            let resumed = try store.resume(actual, projectID: context.project.id, worktreeID: context.worktree.id, select: false)
            return try .success(resumed.terminal.id)
        case .addFolder(let name, let parent, let appearance):
            try requireWritable()
            let folder = store.addFolder(try validatedName(name), parentID: parent, in: environmentID)
            if let appearance { store.setAppearance(appearance, for: folder) }
            return try .success(true)
        case .rename(let id, let name, let appearance):
            try requireWritable()
            try await store.rename(id, to: try validatedName(name), appearance: appearance)
            return try .success(true)
        case .moveProject(let project, let folder):
            try requireWritable()
            store.moveProject(project, to: folder)
            return try .success(true)
        case .addWorktreeGroup(let name, let project, let worktree):
            try requireWritable()
            return try .success(store.addWorktreeGroup(try validatedName(name), projectID: project, moving: worktree))
        case .createWorktree(let project, let branch, let remote, let agent, let generic):
            try requireWritable()
            let branch = try validatedName(branch)
            let remote = try await validatedRemote(remote, of: branch, in: project)
            let launch = try launch(agent, generic: generic)
            let runtime = store.nativeRuntime(for: launch, on: .newWorktree, projectID: project)
            let created = try await Task {
                try await store.createWorktree(projectID: project, branch: branch, remote: remote,
                                               command: runtime == nil ? launch.command(on: .newWorktree) : [], select: false)
            }.value
            store.startNative(runtime, launch: launch, in: created)
            return try .success(created.terminal.id)
        case .projectBranches(let project):
            return try await Self.reply(fitting: await store.availableBranches(projectID: project)) { branches, _ in branches }
        case .fetchRemotes(let project):
            try requireWritable()
            try await store.fetchRemotes(projectID: project)
            return try .success(true)
        case .refreshWorktrees(let project):
            try requireWritable()
            await store.refreshWorktrees(project)
            return try .success(true)
        case .moveFolder(let folder, let parent):
            try requireWritable()
            store.moveFolder(folder, to: parent)
            return try .success(true)
        case .removeFolder(let folder):
            try requireWritable()
            store.removeFolder(folder)
            return try .success(true)
        case .moveWorktree(let worktree, let group):
            try requireWritable()
            return try .success(store.moveWorktree(worktree, to: group))
        case .removeWorktreeGroup(let group):
            try requireWritable()
            store.removeWorktreeGroup(group)
            return try .success(true)
        case .useAutomaticName(let terminal):
            try requireWritable()
            store.useAutomaticName(terminal)
            return try .success(true)
        case .gitAction(let id, let key, let action):
            try requireWritable()
            let actions = try requiredActions()
            return await actionLedger.run(key: key) {
                try await actions.perform(action, terminal: id)
                return try .success(true)
            }
        case .cancelGitActions(_, let key):
            return try .success(actionLedger.cancel(key: key))
        case .replyToReview(let id, let key, let thread, let body):
            try requireWritable()
            let actions = try requiredActions()
            return await actionLedger.run(key: key) {
                try await actions.reply(body, to: thread, terminal: id)
                return try .success(true)
            }
        case .draftReply(let id, let prompt):
            try requireWritable()
            return try await .success(requiredActions().draftReply(prompt, terminal: id))
        case .agentAction(let id, let key, let action):
            try requireWritable()
            let actions = try requiredActions()
            return await actionLedger.run(key: key) { try await .success(actions.run(action, terminal: id)) }
        case .fixOptions(let id, let threads):
            return try await .success(requiredActions().fixOptions(threads: threads, terminal: id))
        case .deletableBranch(let removal):
            return try .success(await store.deletableBranch(for: removal))
        case .remove(.orphanWorktree, _), .remove(_, .force):
            throw RemoteError(message: String(localized: "Invalid request."))
        case .remove(let removal, let branch):
            try requireWritable()
            if case .terminal(let id) = removal, let title = store.dirtyPaneTitles(losing: id).first {
                throw RemoteError(message: String(localized: "The pane “\(title)” beside this terminal has unsaved changes. Save or close it in Heka first."))
            }
            try await Task { try await store.performRemoval(removal, branch: branch) }.value
            return try .success(true)
        }
    }

    private var isWritable: Bool { store?.isReadOnly != true }

    private func resolvedEnvironment(_ requested: UUID?) -> UUID {
        RemoteScope.resolved(requested, among: environments?.workspaces.map(\.id) ?? [])
    }

    private func scopedWorkspace(in environmentID: UUID) -> Workspace {
        guard let store else { return Workspace() }
        return RemoteScope.workspace(Workspace(folders: store.folders, projects: store.projects, selection: nil, collapsed: []), in: environmentID)
    }

    private func isVisible(_ id: UUID, in environmentID: UUID) -> Bool {
        guard let store else { return false }
        return RemoteScope.environment(of: id, in: Workspace(folders: store.folders, projects: store.projects, selection: nil, collapsed: [])) == environmentID
    }

    private func requireVisible(_ request: RemoteRequest, in environmentID: UUID) throws {
        guard let store else { return }
        let workspace = Workspace(folders: store.folders, projects: store.projects, selection: nil, collapsed: [])
        let hostPathEnvironment = { EnvironmentRouting.shared.owner(ofHostPath: $0) }
        guard RemoteScope.permits(request, in: environmentID, workspace: workspace, execution: environments?.executionID(of: environmentID), environmentOfHostPath: hostPathEnvironment) else {
            throw RemoteError(message: String(localized: "This item belongs to another environment."))
        }
    }

    @concurrent private nonisolated static func reply<Element: Sendable, Value: Encodable>(
        fitting elements: [Element], limit: Int = .max, _ value: @Sendable ([Element], Int) -> Value
    ) async throws -> RemoteReply {
        try RemoteReply.fitting(elements, limit: limit, value)
    }

    @concurrent private nonisolated static func reply(fitting remote: RemoteSnapshot) async throws -> RemoteReply {
        try RemoteReply.fitting(remote)
    }

    private func validatedRemote(_ remote: String?, of branch: String, in project: UUID) async throws -> String? {
        guard let remote else { return nil }
        let known = await store?.availableBranches(projectID: project) ?? []
        guard known.contains(where: { $0.name == branch && $0.remote == remote }) else {
            throw RemoteError(message: String(localized: "This remote branch isn’t available on the Mac."))
        }
        return remote
    }

    private func launch(_ agent: ConversationAgent?, generic: String? = nil) throws -> AgentLaunch {
        var launch = settings?.agentLaunch ?? AgentLaunch()
        launch.onNewWorktree = agent != nil || generic != nil
        if let generic {
            guard let definition = installedAgents?.host.generic.first(where: { $0.id == generic }) else {
                let name = AgentCatalog.definition(id: generic)?.name ?? settings?.customAgents.first { $0.id == generic }?.name
                throw RemoteError(message: name.map { String(localized: "\($0) isn’t installed on the Mac.") }
                                  ?? String(localized: "The Mac doesn’t know the agent “\(generic.prefix(GenericAgent.maximumIDLength))”."))
            }
            launch.generic = definition
            return launch
        }
        guard let agent else { return launch }
        guard installedAgents?.host.agents.contains(agent) == true else {
            throw RemoteError(message: String(localized: "\(agent.title) isn’t installed on the Mac."))
        }
        launch.agent = agent
        launch.generic = nil
        return launch
    }

    private func validatedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 1_024 else { throw RemoteError(message: String(localized: "Invalid name.")) }
        return trimmed
    }

    private func requiredActions() throws -> RemoteRepositoryActions {
        guard let repositoryActions else { throw RemoteError(message: String(localized: "The Mac isn’t ready.")) }
        return repositoryActions
    }

    private func requireWritable() throws {
        guard isWritable else { throw RemoteError(message: String(localized: "The Mac is read-only, so it refused this action. Nothing was changed.")) }
    }

    private func context(_ id: UUID) throws -> TerminalContext {
        guard let context = store?.context(for: id) else { throw RemoteError(message: String(localized: "This terminal no longer exists on the Mac.")) }
        return context
    }

    private func startedSession(_ id: UUID) throws -> TerminalSession {
        guard let store else { throw RemoteError(message: String(localized: "The Mac isn’t ready.")) }
        _ = try context(id)
        guard let context = store.startableContext(for: id) else { throw RemoteError(message: String(localized: "This worktree is being deleted.")) }
        return store.sessions.start(context)
    }

    private func nativeSession(_ id: UUID) throws -> TerminalSession {
        guard let session = store?.sessions.session(id), session.isNative else {
            _ = try context(id)
            throw RemoteError(message: String(localized: "This session no longer runs in Heka’s native runtime."))
        }
        return session
    }

    private func comparableRoot(terminal: UUID, base: ComparisonBranch) async throws -> String {
        let root = try await InspectorService.root(at: context(terminal).worktree.path)
        guard base.isBranchReference,
              (try? await GitInvoker.read(["show-ref", "--verify", "--quiet", base.reference], at: root)) != nil else {
            throw RemoteError(message: String(localized: "This branch is no longer available."))
        }
        return root
    }

    private func validatedURL(_ path: String, terminal: UUID) throws -> URL {
        try validatedURL(path, within: context(terminal).worktree.path)
    }

    private func validatedURL(_ path: String, within rootPath: String) throws -> URL {
        let root = Self.resolved(rootPath)
        let url = Self.resolved(path)
        guard url.path == root.path || url.path.hasPrefix(root.path + "/") else {
            throw RemoteError(message: String(localized: "The file is outside this worktree."))
        }
        return url
    }

    private static func isValid(_ request: AgentPanelRequest) -> Bool {
        [request.panelID, request.actionID, request.itemID ?? ""].allSatisfy { $0.utf8.count <= 1_024 } && (request.input?.utf8.count ?? 0) <= 65_536
    }

    private static func resolved(_ path: String) -> URL {
        var existing = URL(fileURLWithPath: path).standardizedFileURL
        var missing: [String] = []
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            missing.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return missing.reduce(existing.resolvingSymlinksInPath()) { $0.appendingPathComponent($1) }
    }

    private static func isRelayed(_ host: NWEndpoint.Host) -> Bool {
        switch host {
        case .ipv4(let address): address == .loopback
        case .ipv6(let address): address == .loopback
        default: false
        }
    }

    private static func deviceIdentifier(in defaults: UserDefaults = .standard) -> UUID {
        let key = "localHost.identifier"
        if let stored = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) { return stored }
        let identifier = UUID()
        defaults.set(identifier.uuidString, forKey: key)
        return identifier
    }

    private static func localAddresses() -> [String] {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return [] }
        defer { freeifaddrs(interfaces) }
        var found: [LocalAddress] = []
        var current: UnsafeMutablePointer<ifaddrs>? = first
        while let item = current {
            defer { current = item.pointee.ifa_next }
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  item.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                let value = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if (try? RemoteProtocol.host(value)) != nil {
                    found.append(LocalAddress(interface: String(cString: item.pointee.ifa_name), value: value))
                }
            }
        }
        return LocalAddress.reachable(found)
    }
}

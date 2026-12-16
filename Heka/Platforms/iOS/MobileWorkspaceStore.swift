import Foundation
import Network
import Observation

@MainActor @Observable final class MobileWorkspaceStore {
    enum Status: Equatable { case disconnected, connecting, connected, failed(String) }

    private struct InterruptedInput: LocalizedError {
        var errorDescription: String? { String(localized: "Connection interrupted. Check the session before sending again.") }
    }

    private struct QueuedInput {
        let data: Data
        let terminal: UUID
        let message: String?
        let completion: (Error?) -> Void
    }

    private(set) var savedHosts: [SavedHost] {
        didSet { MobileSavedHosts.save(savedHosts, selection: selectedHostID) }
    }
    private(set) var selectedHostID: UUID? {
        didSet { MobileSavedHosts.save(savedHosts, selection: selectedHostID) }
    }
    private(set) var route: RemoteRoute?
    private(set) var pairingCode: String
    private(set) var status: Status = .disconnected
    private(set) var workspace = Workspace() {
        didSet { activityValues.keep(workspace) }
    }
    private(set) var environments: [EnvironmentSummary] = []
    private(set) var activeEnvironmentID: UUID
    private(set) var session: MobileTerminalSession?
    private(set) var connectionID = UUID()
    private(set) var repositoryRevision = 0
    private(set) var conversationRevision = 0
    private(set) var installedAgents: [ConversationAgent] = []
    private(set) var activity = SidebarActivity() {
        didSet {
            activityValues.update(activity)
            observeAttention()
        }
    }
    var notifications = MobileWorkspaceStore.savedNotifications() {
        didSet {
            guard notifications != oldValue else { return }
            saveNotifications()
            observeAttention()
        }
    }
    private var expanded: Set<UUID> = []
    private(set) var agentLaunch = AgentLaunch()
    private(set) var busyProjects: Set<UUID> = []
    let windowSelection = WindowSelection()
    var selection: UUID? {
        get { windowSelection.id }
        set { windowSelection.id = newValue }
    }
    var wantsConnection = false
    var error: String?
    @ObservationIgnored private let pairingStores: @Sendable (String) -> any PairingCodeStore
    @ObservationIgnored private var relayPassword: String?
    @ObservationIgnored private var isOnLocalNetwork = true
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private var pairingKey: PairingKey?
    @ObservationIgnored private var pairingDerivation: (code: String, task: Task<PairingKey?, Never>)?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var streamConnection: NWConnection?
    @ObservationIgnored private var streamTerminal: UUID?
    @ObservationIgnored private var pendingInputs: [UUID: (Error?) -> Void] = [:]
    @ObservationIgnored private var inputTimeouts: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var queuedInputs: [QueuedInput] = []
    @ObservationIgnored private var streamReady = false
    @ObservationIgnored private let activityValues = MobileActivityValues()
    @ObservationIgnored var attention = AgentAttention()
    @ObservationIgnored let notificationDelivery = AgentNotifications()

    init(pairingStores: @escaping @Sendable (String) -> any PairingCodeStore = PairingCodeStores.make(account:)) {
        self.pairingStores = pairingStores
        let saved = MobileSavedHosts.load()
        let selected = saved.hosts.first { $0.id == saved.selection }
        savedHosts = saved.hosts
        selectedHostID = selected?.id
        activeEnvironmentID = Self.savedEnvironment(for: selected?.id)
        var loadFailure: String?
        do { pairingCode = try selected.flatMap { try pairingStores($0.pairingAccount).load() } ?? "" } catch {
            pairingCode = ""
            loadFailure = error.localizedDescription
        }
        relayPassword = selected.flatMap { try? pairingStores($0.relayPasswordAccount).load() }
        route = selected?.routes(relayPassword: relayPassword, relayFirst: false).first
        wantsConnection = route != nil && !pairingCode.isEmpty
        error = loadFailure
        windowSelection.didChange = { [weak self] _ in
            self?.session = nil
            self?.observeAttention()
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let isLocal = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor [weak self] in self?.networkChanged(isLocal: isLocal) }
        }
        pathMonitor.start(queue: .main)
    }

    private func networkChanged(isLocal: Bool) {
        guard isLocal != isOnLocalNetwork else { return }
        isOnLocalNetwork = isLocal
        if status != .connected, let first = routes.first { route = first }
    }

    var isConnected: Bool { status == .connected }
    var selectedHost: SavedHost? { savedHosts.first { $0.id == selectedHostID } }
    var context: TerminalContext? { TerminalContext(terminalID: selection, in: workspace.projects) }
    var statusText: String {
        switch status {
        case .disconnected: String(localized: "Disconnected")
        case .connecting: String(localized: "Connecting to the Mac…")
        case .connected: String(localized: "Connected to \(selectedHost?.name ?? "")")
        case .failed(let message): message
        }
    }

    func connect(to address: String, pairingCode code: String) throws {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try RemoteProtocol.host(value)
        _ = try RemotePairing.normalized(code)
        let known = savedHosts.first { $0.addresses.contains(value) }
        let saved = (known ?? SavedHost(name: value, addresses: [value])).preferring(.direct(value))
        try pairingStores(saved.pairingAccount).save(code)
        remember(saved, replacing: [known].compactMap(\.self))
        open(saved, pairingCode: code, relayPassword: try? pairingStores(saved.relayPasswordAccount).load())
    }

    func pair(with invitation: PairingInvitation) throws {
        let matches = savedHosts.filter { $0.matches(invitation) }
        let known = matches.first { $0.id == invitation.hostID } ?? matches.first
        var saved = SavedHost(id: invitation.hostID, name: invitation.name, addresses: invitation.addresses,
                              pairingAccount: known?.pairingAccount, isScanned: true, relay: invitation.relay?.server)
        if let working = known?.addresses.first, saved.addresses.contains(working) { saved = saved.preferring(.direct(working)) }
        try pairingStores(saved.pairingAccount).save(invitation.code)
        if let relay = invitation.relay {
            try pairingStores(saved.relayPasswordAccount).save(relay.password)
        } else {
            try? pairingStores(saved.relayPasswordAccount).delete()
        }
        for duplicate in matches where duplicate.pairingAccount != saved.pairingAccount {
            try? pairingStores(duplicate.pairingAccount).delete()
        }
        for duplicate in matches where duplicate.relayPasswordAccount != saved.relayPasswordAccount {
            try? pairingStores(duplicate.relayPasswordAccount).delete()
        }
        remember(saved, replacing: matches)
        open(saved, pairingCode: invitation.code, relayPassword: invitation.relay?.password)
    }

    func select(_ saved: SavedHost) throws {
        guard saved.id != selectedHostID || !wantsConnection else { return }
        guard let code = try pairingStores(saved.pairingAccount).load(), !code.isEmpty else {
            throw RemoteError(message: String(localized: "This Mac’s pairing code is missing. Scan its QR code again."))
        }
        let relayPassword = try? pairingStores(saved.relayPasswordAccount).load()
        guard !saved.routes(relayPassword: relayPassword, relayFirst: false).isEmpty else {
            throw RemoteError(message: String(localized: "This Mac’s relay password is missing. Scan its QR code again."))
        }
        open(saved, pairingCode: code, relayPassword: relayPassword)
    }

    func forget(_ saved: SavedHost) throws {
        try pairingStores(saved.pairingAccount).delete()
        try? pairingStores(saved.relayPasswordAccount).delete()
        if saved.id == selectedHostID {
            disconnect()
            selectedHostID = nil
            route = nil
            relayPassword = nil
            pairingCode = ""
            pairingKey = nil
            pairingDerivation = nil
            resetWorkspace()
        }
        savedHosts.removeAll { $0.id == saved.id }
    }

    private func remember(_ saved: SavedHost, replacing known: [SavedHost]) {
        var hosts = savedHosts
        let replaced = Set([saved.id] + known.map(\.id))
        let index = hosts.firstIndex { replaced.contains($0.id) } ?? hosts.endIndex
        hosts.removeAll { replaced.contains($0.id) }
        hosts.insert(saved, at: min(index, hosts.endIndex))
        savedHosts = hosts
    }

    private func open(_ saved: SavedHost, pairingCode code: String, relayPassword: String?) {
        stopStream()
        if saved.id != selectedHostID { resetWorkspace() }
        selectedHostID = saved.id
        activeEnvironmentID = Self.savedEnvironment(for: saved.id)
        self.relayPassword = relayPassword
        route = saved.routes(relayPassword: relayPassword, relayFirst: !isOnLocalNetwork).first
        pairingCode = code
        pairingKey = nil
        pairingDerivation = nil
        status = .connecting
        connectionID = UUID()
        wantsConnection = true
    }

    private func resetWorkspace() {
        workspace = Workspace()
        environments = []
        activeEnvironmentID = Self.savedEnvironment(for: selectedHostID)
        installedAgents = []
        agentLaunch = AgentLaunch()
        activity = SidebarActivity()
        selection = nil
    }

    private var routes: [RemoteRoute] {
        selectedHost?.routes(relayPassword: relayPassword, relayFirst: !isOnLocalNetwork) ?? []
    }

    private func tryNextRoute() {
        let routes = routes
        guard routes.count > 1, let route, let index = routes.firstIndex(of: route) else { return }
        self.route = routes[(index + 1) % routes.count]
    }

    private func rememberWorkingRoute() {
        guard let saved = selectedHost, let route, routes.first != route, routes.contains(route) else { return }
        remember(saved.preferring(route), replacing: [])
    }

    func requiredRoute() throws -> RemoteRoute {
        guard let route else { throw RemoteError(message: String(localized: "The Mac is disconnected.")) }
        return route
    }

    func disconnect() {
        wantsConnection = false
        stopStream()
        status = .disconnected
    }

    private func stopStream() {
        generation = UUID()
        streamConnection?.cancel()
        streamConnection = nil
        streamTerminal = nil
        cancelInputs(keepingQueuedFor: nil)
        activity = SidebarActivity()
    }

    func watch(prefersChat: Bool) async {
        guard wantsConnection else { return }
        let selectedID = selection
        cancelInputs(keepingQueuedFor: selectedID)
        if session?.isChat == true, !prefersChat { session = nil }
        let token = UUID()
        generation = token
        streamReady = false
        let resumesStream = status == .connected
        if status != .connected { status = .connecting }
        do {
            let key = try await requiredPairingKey()
            guard generation == token else { return }
            let connection = try RemoteChannel.connection(to: try requiredRoute(), key: key)
            streamConnection = connection
            streamTerminal = selectedID
            defer {
                connection.cancel()
                if generation == token {
                    streamConnection = nil
                    streamTerminal = nil
                    cancelInputs(keepingQueuedFor: selection == selectedID ? nil : selection)
                }
            }
            try await withTaskCancellationHandler {
                let request = RemoteRequest.watch(version: RemoteProtocol.version, terminal: selectedID, prefersChat: prefersChat,
                                                  environment: activeEnvironmentID)
                var first = true
                while !Task.isCancelled {
                    let event: RemoteEvent = try await (first ? RemoteChannel.firstEvent(after: request, on: connection) : RemoteChannel.receive(on: connection))
                    first = false
                    guard generation == token, !Task.isCancelled else { return }
                    if case .failure(let message) = event { throw RemoteError(message: message, isPermanent: true) }
                    if status != .connected {
                        status = .connected
                        rememberWorkingRoute()
                    }
                    if !streamReady {
                        streamReady = true
                        if resumesStream {
                            repositoryRevision += 1
                            conversationRevision += 1
                        }
                        if selection == selectedID { session?.resendGrid() }
                        sendQueuedInputs()
                    }
                    switch event {
                    case .workspace(let value):
                        if workspace != value { workspace = value }
                        if selectedID != nil, selection == selectedID, context == nil { selection = nil; session = nil }
                    case .environments(let summaries, let active):
                        if environments != summaries { environments = summaries }
                        if active != activeEnvironmentID { rememberEnvironment(active) }
                    case .terminal(let snapshot):
                        guard selection == selectedID else { continue }
                        if session?.identity != snapshot.identity || session?.isChat != snapshot.isChat {
                            session = MobileTerminalSession(identity: snapshot.identity, isChat: snapshot.isChat) { [weak self] data in
                                guard let self, let selectedID, self.isConnected else { return }
                                self.enqueueInput(data, terminal: selectedID, message: nil) { error in
                                    if let error, !(error is InterruptedInput), self.error == nil { self.error = error.localizedDescription }
                                }
                            } requestGrid: { [weak self] grid in
                                guard let self, let selectedID else { return }
                                self.requestGrid(grid, terminal: selectedID)
                            }
                        }
                        if session?.apply(snapshot) == false {
                            session = nil
                            connectionID = UUID()
                            return
                        }
                    case .terminalClosed:
                        if selection == selectedID { selection = nil }
                        return
                    case .failure: break
                    case .inputResult(let request, let error):
                        inputTimeouts.removeValue(forKey: request)?.cancel()
                        pendingInputs.removeValue(forKey: request)?(error.map { RemoteError(message: $0) })
                    case .repositoryChanged: repositoryRevision += 1
                    case .conversationsChanged: conversationRevision += 1
                    case .installedAgents(let agents): installedAgents = agents
                    case .activity(let value): if activity != value { activity = value }
                    case .agentLaunch(let launch): agentLaunch = launch
                    }
                }
            } onCancel: { connection.cancel() }
        } catch {
            guard generation == token, !Task.isCancelled else { return }
            status = .failed(error.localizedDescription)
            activity = SidebarActivity()
            guard (error as? RemoteError)?.isPermanent != true else { wantsConnection = false; return }
            if !streamReady { tryNextRoute() }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if generation == token, wantsConnection { connectionID = UUID() }
        }
    }

    var hasSeveralEnvironments: Bool { environments.count > 1 }

    func switchEnvironment(to id: UUID) {
        guard id != activeEnvironmentID else { return }
        rememberEnvironment(id)
        workspace = Workspace()
        selection = nil
        connectionID = UUID()
    }

    private func rememberEnvironment(_ id: UUID) {
        activeEnvironmentID = id
        guard let hostID = selectedHostID else { return }
        UserDefaults.standard.set(id.uuidString, forKey: Self.environmentKey(for: hostID))
    }

    private static func environmentKey(for hostID: UUID) -> String { "environment.\(hostID.uuidString)" }

    private static func savedEnvironment(for hostID: UUID?) -> UUID {
        hostID.flatMap { UserDefaults.standard.string(forKey: environmentKey(for: $0)) }.flatMap(UUID.init(uuidString:)) ?? HekaEnvironment.mainID
    }

    func suspend() {
        status = .disconnected
    }

    func input(_ data: Data, terminal: UUID, message: String? = nil) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            enqueueInput(data, terminal: terminal, message: message) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    private func enqueueInput(_ data: Data, terminal: UUID, message: String?, completion: @escaping (Error?) -> Void) {
        guard isConnected, selection == terminal else {
            completion(RemoteError(message: String(localized: "Reconnect to the Mac before sending.")))
            return
        }
        guard streamReady, streamTerminal == terminal, let connection = streamConnection else {
            queuedInputs.append(QueuedInput(data: data, terminal: terminal, message: message, completion: completion))
            return
        }
        let id = UUID()
        pendingInputs[id] = completion
        do {
            try RemoteChannel.enqueue(RemoteRequest.streamInput(request: id, terminal: terminal, data: data, message: message), on: connection) { [weak self] error in
                Task { @MainActor in self?.finishInput(id, error: error) }
            }
        } catch {
            finishInput(id, error: error)
            return
        }
        inputTimeouts[id] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            guard let self, pendingInputs[id] != nil else { return }
            finishInput(id, error: RemoteError(message: String(localized: "Sending not confirmed. Check the session before sending again.")))
            connection.cancel()
        }
    }

    private func requestGrid(_ grid: TerminalGridSize, terminal: UUID) {
        guard streamReady, streamTerminal == terminal, let connection = streamConnection else { return }
        try? RemoteChannel.enqueue(RemoteRequest.resizeTerminal(terminal: terminal, size: grid), on: connection) { _ in }
    }

    private func sendQueuedInputs() {
        let queued = queuedInputs
        queuedInputs.removeAll()
        for input in queued {
            enqueueInput(input.data, terminal: input.terminal, message: input.message, completion: input.completion)
        }
    }

    private func finishInput(_ id: UUID, error: Error?) {
        inputTimeouts.removeValue(forKey: id)?.cancel()
        pendingInputs.removeValue(forKey: id)?(error)
    }

    func requiredPairingKey() async throws -> PairingKey {
        if let pairingKey { return pairingKey }
        let code = pairingCode
        let derivation: Task<PairingKey?, Never>
        if let pending = pairingDerivation, pending.code == code {
            derivation = pending.task
        } else {
            derivation = Task { try? await PairingKey.derive(from: code) }
            pairingDerivation = (code, derivation)
        }
        let key = await derivation.value
        if pairingDerivation?.code == code { pairingDerivation = nil }
        guard let key else {
            throw RemoteError(message: String(localized: "Enter the pairing code shown on the Mac in Settings → Mobile Control."), isPermanent: true)
        }
        if pairingCode == code { pairingKey = key }
        return key
    }

    private func cancelInputs(keepingQueuedFor terminal: UUID?) {
        for timeout in inputTimeouts.values { timeout.cancel() }
        inputTimeouts.removeAll()
        let dropped = queuedInputs.filter { terminal == nil || $0.terminal != terminal }
        let pending = Array(pendingInputs.values) + dropped.map(\.completion)
        pendingInputs.removeAll()
        queuedInputs.removeAll { terminal == nil || $0.terminal != terminal }
        for completion in pending {
            completion(InterruptedInput())
        }
    }

    func launch(_ agent: ConversationAgent, in context: TerminalContext) async {
        do {
            let _: Bool = try await call(.launchAgent(terminal: context.terminal.id, agent: agent))
        } catch { self.error = error.localizedDescription }
    }

    func sendMessage(_ text: String, terminal: UUID) async throws {
        let _: Bool = try await call(.sendMessage(terminal: terminal, text: text))
    }

    func interrupt(terminal: UUID) async throws {
        let _: Bool = try await call(.interrupt(terminal: terminal))
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse, terminal: UUID) async throws {
        let _: Bool = try await call(.respondApproval(terminal: terminal, approval: approvalID, response: response))
    }

    func setAgentOptions(model: String?, effort: String?, terminal: UUID) async throws {
        let _: Bool = try await call(.setAgentOptions(terminal: terminal, model: model, effort: effort))
    }

    func setAgentMode(_ mode: String, terminal: UUID) async throws {
        let _: Bool = try await RemoteChannel.call(.setAgentMode(terminal: terminal, mode: mode),
                                                   route: try requiredRoute(), key: try await requiredPairingKey())
    }

    func performPanel(_ request: AgentPanelRequest, terminal: UUID) async throws {
        let _: Bool = try await call(.performPanel(terminal: terminal, request: request))
    }

    func closePanel(_ id: String, terminal: UUID) async throws {
        let _: Bool = try await call(.closePanel(terminal: terminal, panel: id))
    }

    func busy<Value>(_ projectID: UUID, _ operation: () async throws -> Value) async throws -> Value {
        guard !busyProjects.contains(projectID) else { throw RemoteError(message: String(localized: "A Git operation is already in progress on this project.")) }
        busyProjects.insert(projectID)
        defer { busyProjects.remove(projectID) }
        return try await operation()
    }

    func terminalSummary(_ id: UUID) -> TerminalSummary? {
        activityValues.terminalSummary(id)
    }

    func branch(at path: String) -> GitBranch? {
        activityValues.branch(at: path)
    }

    func isExpanded(_ id: UUID) -> Bool { expanded.contains(id) }

    func setExpanded(_ id: UUID, _ isExpanded: Bool) {
        if isExpanded { expanded.insert(id) } else { expanded.remove(id) }
    }

    func newTerminal(in context: TerminalContext) async {
        await newTerminal(projectID: context.project.id, worktreeID: context.worktree.id)
    }

    func newTerminal(projectID: UUID, worktreeID: UUID, opensShell: Bool = false) async {
        do {
            let id: UUID = try await call(.newTerminal(project: projectID, worktree: worktreeID, opensShell: opensShell))
            selection = id
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor struct MobileInspectorSource: InspectorSource {
    let hostID: UUID?
    let worktree: UUID
    let store: MobileWorkspaceStore

    var feedScope: String { "\(hostID?.uuidString ?? "-")/\(worktree)" }

    private func request<Value: Decodable & Sendable>(_ request: (UUID) -> RemoteRequest) async throws -> Value {
        guard store.wantsConnection, store.selectedHostID == hostID, let context = store.context, context.worktree.id == worktree else {
            throw RemoteError(message: String(localized: "The Mac is disconnected."))
        }
        return try await RemoteChannel.call(request(context.terminal.id).scoped(to: store.activeEnvironmentID), route: try store.requiredRoute(),
                                           key: try await store.requiredPairingKey())
    }

    func children(at url: URL) async throws -> ExplorerListing {
        try await request { .children(terminal: $0, path: url.path) }
    }
    func textFile(_ url: URL) async throws -> String {
        try await request { .text(terminal: $0, path: url.path) }
    }
    func localGit(at path: String) async throws -> LocalGitSnapshot {
        try await request { .git(terminal: $0) }
    }
    func remote(_ snapshot: LocalGitSnapshot) async throws -> RemoteSnapshot {
        try await request { .github(terminal: $0) }
    }
    func diff(_ change: GitChange, in scope: GitChangeScope, at root: String) async throws -> GitDiff {
        let value: RemoteDiff = switch scope {
        case .staged: try await request { .diff(terminal: $0, change: change, including: [.staged]) }
        case .unstaged: try await request { .diff(terminal: $0, change: change, including: [.unstaged]) }
        case .branch(let base): try await request { .comparisonDiff(terminal: $0, base: base, change: change) }
        }
        return value.diff
    }
    func branches(at root: String) async throws -> GitBranchList {
        try await request { .branches(terminal: $0) }
    }
    func comparison(with base: ComparisonBranch, at root: String) async throws -> BranchComparison {
        try await request { .comparison(terminal: $0, base: base) }
    }
    func conversations(at path: String, fresh: Bool) async throws -> [AgentConversation] {
        try await request { .conversations(terminal: $0, fresh: fresh) }
    }
    func resume(_ conversation: AgentConversation, context: TerminalContext) async throws {
        let id: UUID = try await request { .resume(terminal: $0, conversation: conversation) }
        store.selection = id
    }
    func repositoryChanges(at path: String) async -> AsyncStream<Void> {
        changes { [store] in (store.repositoryRevision, store.isConnected) }
    }
    func conversationChanges() async -> AsyncStream<Void> {
        changes { [store] in (store.conversationRevision, store.isConnected) }
    }

    private func changes(_ revision: @escaping @MainActor () -> (Int, Bool)) -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task { @MainActor in
                var last: (Int, Bool)?
                while !Task.isCancelled {
                    let (changed, signal) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
                    let value = withObservationTracking(revision) { signal.yield() }
                    if value.1, last.map({ $0 != value }) ?? true { continuation.yield() }
                    last = value
                    for await _ in changed { break }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

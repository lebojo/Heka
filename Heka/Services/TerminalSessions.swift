import AppKit
import SwiftTerm
import Observation
import OSLog

@MainActor @Observable final class TerminalSession: NSObject, TerminalProcessReceiver {
    enum InputOrigin: Sendable {
        case local
        case remote
    }

    enum EnvironmentLaunch: Equatable, Sendable {
        case starting(String)
        case running
        case unavailable(String)
    }

    let view: ActivityTerminalView
    private(set) var hasExited = false
    private(set) var exitCode: Int32?
    private(set) var title = ""
    let path: String
    let terminalID: UUID
    let isFloating: Bool
    let environmentID: UUID
    let identity = UUID()
    let transcript = SessionTranscript()
    private(set) var outputRevision = 0
    private(set) var isLaunchingAgent = false
    @ObservationIgnored private let sessionShell: LoginShell.SessionShell
    @ObservationIgnored private var mirrorModes = TerminalMirrorModes()
    @ObservationIgnored private var cachedScreen: TerminalScreen?
    @ObservationIgnored private var screenRevision = -1
    @ObservationIgnored private var transcriptRevision = -1
    @ObservationIgnored private lazy var journalMonitor = AgentJournalMonitor(transcript: transcript)
    @ObservationIgnored private var chatViewers = 0
    @ObservationIgnored private var chatRelease: Task<Void, Never>?
    @ObservationIgnored private var transcriptRefresh: Task<Void, Never>?
    @ObservationIgnored private var promptRefresh: Task<Void, Never>?
    @ObservationIgnored private var nativeFlush: Task<Void, Never>?
    @ObservationIgnored private var nativeGate = ChangeGate<AgentTurn>()
    @ObservationIgnored private var pendingWrite: Task<Void, Error>?
    @ObservationIgnored private var containerTerminal: ContainerLaunch.Terminal?
    @ObservationIgnored private(set) var sshTerminal: SSHTerminalLaunch?
    @ObservationIgnored private var environmentStart: Task<Void, Never>?
    @ObservationIgnored private var isStopped = false
    private(set) var environmentLaunch: EnvironmentLaunch?
    private(set) var disconnectedHost: String?

    private(set) var currentDirectory: String
    private(set) var branch: GitBranch?
    private(set) var divergentBranch: GitBranch?
    private(set) var agent: AgentProcess?
    private(set) var agentKind: ConversationAgent?
    private(set) var genericAgent: AgentDefinition?
    private(set) var agentStatus: AgentStatus?
    private(set) var subagents: [Subagent] = []
    private(set) var native: AgentRuntimeSession?
    private(set) var nativeExitNotice: String?
    private(set) var terminalPrompt: TerminalPrompt?
    private(set) var relaunchingAgent: ConversationAgent?
    var skippedSendWarningWithSwitch: Bool?
    @ObservationIgnored private(set) var hadAgent = false
    @ObservationIgnored private(set) var hasStarted = false
    @ObservationIgnored private var isRestored = false
    var isRestoredFromDisk: Bool { isRestored }
    @ObservationIgnored var resume: AgentResume?
    @ObservationIgnored fileprivate weak var owner: TerminalSessions?
    fileprivate(set) var remoteGrid: TerminalGridSize? {
        didSet { view.remoteGrid = remoteGrid }
    }

    init(context: TerminalContext, command rawCommand: [String], keepsShell: Bool = false, environment: [String: String], scrollbackLines: Int? = nil, restoring: TerminalScrollback? = nil,
         owner: TerminalSessions? = nil) {
        let command = context.isInMainEnvironment ? AgentDefinition.expandingHome(rawCommand, home: NSHomeDirectory())
            : SSHTargets.shared.isSSH(context.environmentID) ? rawCommand : AgentDefinition.expandingHome(rawCommand, home: EnvironmentPathMap.containerHome)
        path = context.worktree.path
        terminalID = context.terminal.id
        isFloating = context.isFloating
        environmentID = context.environmentID
        currentDirectory = context.worktree.path
        sessionShell = LoginShell.SessionShell(command: command, keepingShell: keepsShell)
        view = ActivityTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        super.init()
        self.owner = owner
        view.receiver = self
        if let scrollbackLines { view.changeScrollback(scrollbackLines) }
        if let restoring {
            view.replay(restoring)
            isRestored = true
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            hasExited = true
            view.feed(text: String(localized: "The folder is no longer accessible:") + "\r\n\(path)\r\n")
            return
        }
        guard context.isInMainEnvironment else {
            startInEnvironment(ContainerLaunch.Terminal(hostDirectory: path, command: command, keepsShell: keepsShell, terminalID: context.terminal.id,
                                                        projectID: context.isFloating ? nil : context.project.id,
                                                        worktreeID: context.isFloating ? nil : context.worktree.id))
            return
        }
        var env = LoginShell.terminalEnvironment(inheriting: ProcessInfo.processInfo.environment)
        environment.forEach { env[$0.key] = $0.value }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Heka"
        let workspaceContext = context.isFloating ? nil : context
        env["HEKA_PROJECT_ID"] = workspaceContext?.project.id.uuidString
        env["HEKA_WORKTREE_ID"] = workspaceContext?.worktree.id.uuidString
        env["HEKA_TERMINAL_ID"] = workspaceContext?.terminal.id.uuidString
        env["HEKA_WORKSPACE_ID"] = context.isFloating && context.workspaceID != HekaEnvironment.mainID ? context.workspaceID.uuidString : nil
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        let userShell = LoginShell.path(environment: env)
        if !command.isEmpty { env["PATH"] = LoginShell.combinedPath(env["PATH"], adding: LoginShell.cachedSearchPath(shell: userShell)) }
        let shell = LoginShell.session(running: command, keepingShell: keepsShell, shell: userShell)
        view.process.startProcess(executable: shell.executable, args: shell.arguments, environment: env.map { "\($0.key)=\($0.value)" }, currentDirectory: path)
        guard view.process.running else {
            hasExited = true
            view.feed(text: String(localized: "Couldn’t start the terminal.") + "\r\n")
            return
        }
        _ = fcntl(view.process.childfd, F_SETFD, FD_CLOEXEC)
        hasStarted = true
    }

    var terminalAgent: TerminalAgent? {
        agentKind.map(TerminalAgent.integrated) ?? genericAgent.map { .generic($0.reference) }
    }

    var isNative: Bool { native != nil }
    var keepsScrollback: Bool { native == nil && resume == nil && !SSHTargets.shared.isSSH(environmentID) }
    var isInContainer: Bool { containerTerminal != nil }

    var isEnvironmentUnavailable: Bool {
        if case .unavailable = environmentLaunch { return true }
        return false
    }
    var hasChatAgent: Bool { agent != nil || native != nil || relaunchingAgent != nil }

    var runtimeRelaunch: RuntimeRelaunch {
        RuntimeRelaunch(process: agent, options: transcript.options, isNative: isNative, hasExited: hasExited,
                        returnsToShell: sessionShell != .none && !isInContainer, relaunching: relaunchingAgent)
    }

    var hasEndedAgent: Bool {
        guard hasStarted else { return false }
        return hasExited || hadAgent || (resume != nil && hasLeftResumeCommand)
    }

    private var hasLeftResumeCommand: Bool {
        LoginShell.hasLeftCommand(shellArguments)
    }

    private var shellArguments: [String] {
        guard isInContainer else { return AgentProcess.arguments(of: view.process.shellPid) }
        return guest?.arguments ?? []
    }

    var guest: GuestTerminal? {
        guard let containerTerminal, hasStarted, !hasExited else { return nil }
        return GuestTerminal(snapshot: ContainerProcessProbes.shared.snapshot(for: environmentID), marker: containerTerminal.marker,
                             pathMap: EnvironmentRouting.shared.target(for: environmentID)?.pathMap ?? .unreachable)
    }

    func terminalReceived(_ slice: ArraySlice<UInt8>) {
        mirrorModes.append(slice)
        outputRevision += 1
        scheduleTranscriptRefresh()
        schedulePromptRefresh()
    }

    func terminalUsedLocally() {
        takeBackGrid()
    }

    func takeBackGrid() {
        owner?.takeBackGrid(of: terminalID)
    }

    func acquireChat() {
        chatViewers += 1
        chatRelease?.cancel()
        chatRelease = nil
        journalMonitor.attach(native == nil ? agentJournal : nil)
        scheduleTranscriptRefresh()
        updatePrompt()
    }

    func releaseChat() {
        chatViewers = max(0, chatViewers - 1)
        guard chatViewers == 0 else { return }
        chatRelease = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard let self, chatViewers == 0 else { return }
            chatRelease = nil
            journalMonitor.suspend()
        }
    }

    private func scheduleTranscriptRefresh() {
        guard chatViewers > 0, transcript.source == .terminal, transcriptRefresh == nil else { return }
        transcriptRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self else { return }
            transcriptRefresh = nil
            updateTranscript()
        }
    }

    private func schedulePromptRefresh() {
        guard chatViewers > 0, promptRefresh == nil else { return }
        promptRefresh = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard let self else { return }
            promptRefresh = nil
            updatePrompt()
        }
    }

    private func updatePrompt() {
        let prompt = chatViewers > 0 && native == nil && agent != nil && !hasExited
            ? TerminalPrompt(screen: view.visibleLines, isWaiting: agentStatus == .waitingForInput) : nil
        if terminalPrompt != prompt { terminalPrompt = prompt }
    }

    private func updateTranscript() {
        guard transcript.source == .terminal, (transcriptRevision != outputRevision || transcript.messages.isEmpty) else { return }
        transcriptRevision = outputRevision
        transcript.update(screen: view.recentText(limit: 65_536))
    }

    func send(_ data: Data, message: String? = nil, from origin: InputOrigin) async throws {
        guard data.count <= 65_536 else { throw WorkspaceError(message: String(localized: "Message too long (64 KB maximum).")) }
        if message != nil { try ensureNotRelaunching() }
        if let native, let message {
            try await native.send(message)
            return
        }
        let previous = pendingWrite
        let next = Task {
            _ = await previous?.result
            try await write(data, message: message, from: origin)
        }
        pendingWrite = next
        try await next.value
    }

    var lastOutput: Date { view.lastOutput }

    func recentLines(_ count: Int) -> String {
        view.recentLines(count)
    }

    func type(_ text: String, submitting: Bool, from origin: InputOrigin) async throws {
        if let native {
            try await native.type(text, submitting: submitting)
            return
        }
        try ensureNotRelaunching()
        guard submitting else {
            try await send(pasted(text), from: origin)
            return
        }
        let message = text.isEmpty || isShellInForeground ? nil : text
        try await send(Data((text + "\r").utf8), message: message, from: origin)
    }

    func press(_ keys: [TerminalKey], from origin: InputOrigin) async throws {
        if let native {
            try await native.press(keys)
            return
        }
        for (index, key) in keys.enumerated() {
            if index > 0 { try await Task.sleep(for: .milliseconds(50)) }
            try await send(Data(key.bytes(applicationCursor: view.usesApplicationCursor)), from: origin)
        }
    }

    func conversation() async throws -> [SessionMessage] {
        if let native { return native.transcript.messages }
        guard let journal = agentJournal else {
            throw WorkspaceError(message: String(localized: "No agent conversation found in this terminal. Read its screen instead, without --reply or --messages."))
        }
        return await journal.makeReader()(journal.url).messages
    }

    private func ensureNotRelaunching() throws {
        guard let relaunchingAgent else { return }
        throw WorkspaceError(message: String(localized: "\(relaunchingAgent.title) is being relaunched with the SDK. Send your message once it has restarted."))
    }

    private func pasted(_ text: String) -> Data {
        guard text.contains(where: \.isNewline), view.usesBracketedPaste else { return Data(text.utf8) }
        return Data(("\u{1b}[200~" + text + "\u{1b}[201~").utf8)
    }

    func run(_ command: AgentCommand, from origin: InputOrigin) async throws {
        if let native {
            try await native.send(command.text)
            return
        }
        try ensureNotRelaunching()
        guard agent != nil else { throw WorkspaceError(message: String(localized: "No agent is running in this terminal.")) }
        try await send(command.input, message: command.text, from: origin)
    }

    func launch(_ agent: ConversationAgent, skippingPermissions: Bool, from origin: InputOrigin) async throws {
        try await prepareLaunch()
        isLaunchingAgent = true
        defer { isLaunchingAgent = false }
        if let runtime = owner?.nativeRuntime(for: agent, in: environmentID) {
            try await startNative(runtime, agent: agent, skippingPermissions: skippingPermissions)
            return
        }
        let account = try owner?.launchAccount(for: agent, in: environmentID)
        let command = agent.command(agent.launchCommand(skippingPermissions: skippingPermissions), inAccount: account)
        try await type(command.map(TerminalAttachScript.shellQuoted).joined(separator: " "), from: origin)
    }

    func launch(_ definition: AgentDefinition, resuming: Bool, from origin: InputOrigin) async throws {
        guard let command = resuming ? definition.resumeCommand : definition.command else {
            throw WorkspaceError(message: String(localized: "\(definition.name) has no command to resume its last session."))
        }
        try await prepareLaunch()
        isLaunchingAgent = true
        defer { isLaunchingAgent = false }
        try await type(ShellWords.line(command, expandingHome: true), from: origin)
    }

    private func prepareLaunch() async throws {
        if native?.hasLostAttachedTerminal == true { await endNative(notice: native?.transcript.exitError) }
        guard self.agent == nil, genericAgent == nil, native == nil, !isLaunchingAgent, isShellInForeground else {
            throw WorkspaceError(message: String(localized: "The terminal isn’t at the shell prompt. Finish the current command before launching an agent."))
        }
    }

    private func type(_ command: String, from origin: InputOrigin) async throws {
        try await send(Data(("\u{15}" + command + "\r").utf8), from: origin)
        try await waitForForegroundCommand()
    }

    var acceptsBracketedPaste: Bool { view.usesBracketedPaste }

    func ensureAgentCanReceiveText() throws {
        guard native != nil || (!isShellInForeground && acceptsBracketedPaste) else {
            throw WorkspaceError(message: String(localized: "This terminal is a plain shell, not an agent: the text could run as commands. Start an agent in it first."))
        }
    }

    var isShellInForeground: Bool {
        if isInContainer {
            guard let guest, guest.isRootInForeground else { return false }
            return sessionShell.isRunning { guest.arguments }
        }
        guard !hasExited, tcgetpgrp(view.process.childfd) == view.process.shellPid else { return false }
        return sessionShell.isRunning { AgentProcess.arguments(of: view.process.shellPid) }
    }

    private func waitForForegroundCommand() async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while isShellInForeground, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func write(_ data: Data, message: String?, from origin: InputOrigin) async throws {
        guard !hasExited else { throw WorkspaceError(message: String(localized: "This session has ended.")) }
        if case .starting(let name) = environmentLaunch {
            throw WorkspaceError(message: String(localized: "\(name) is starting. Try again once the terminal is ready."))
        }
        guard let message else {
            deliver(Array(data)[...], from: origin)
            return
        }
        guard !isShellInForeground else { throw WorkspaceError(message: String(localized: "The agent stopped: the message wasn’t sent to the shell.")) }
        var data = data
        if data.first == 21 {
            deliver([21][...], from: origin)
            data.removeFirst()
        }
        updateTranscript()
        let sentID = transcript.sent(message)
        guard data.last == 13, view.usesBracketedPaste else {
            deliver(Array(data)[...], from: origin)
            return
        }
        do { try await submitAsSinglePaste(data.dropLast(), from: origin) } catch {
            if let sentID { transcript.withdraw(sentID) }
            throw error
        }
    }

    private func submitAsSinglePaste(_ text: Data, from origin: InputOrigin) async throws {
        var paste = Data("\u{1b}[200~".utf8)
        paste.append(text)
        paste.append(Data("\u{1b}[201~".utf8))
        deliver(Array(paste)[...], from: origin)
        try await Task.sleep(for: .milliseconds(50))
        guard !hasExited else { throw WorkspaceError(message: String(localized: "This session has ended.")) }
        deliver([13][...], from: origin)
    }

    private func deliver(_ bytes: ArraySlice<UInt8>, from origin: InputOrigin) {
        switch origin {
        case .local: view.send(source: view, data: bytes)
        case .remote: view.sendRemoteInput(bytes)
        }
    }

    func screen() -> TerminalScreen? {
        let size = view.terminalDimensions
        if let cachedScreen, screenRevision == outputRevision, cachedScreen.columns == size.cols, cachedScreen.rows == size.rows {
            return cachedScreen
        }
        guard let content = view.terminalContentSnapshot(region: TerminalScreen.region(columns: size.cols)) else { return nil }
        let screen = TerminalScreen(content: content, cursorStyle: view.terminalStateSnapshot().cursorStyle,
                                    modes: mirrorModes, previous: cachedScreen)
        cachedScreen = screen
        screenRevision = outputRevision
        return screen
    }

    func snapshot(previousMessages: [SessionMessage], chat: Bool,
                  screen: TerminalScreen? = nil, previousScreen: TerminalScreen? = nil) -> RemoteTerminalSnapshot {
        let output = chat ? Data() : (screen ?? self.screen())?.output(after: previousScreen) ?? Data()
        let messages = chat ? transcript.messages : []
        let delta = SessionTranscriptDelta(previous: previousMessages, current: messages)
        let size = view.terminalDimensions
        return RemoteTerminalSnapshot(identity: identity, isChat: chat, output: output,
                                      columns: size.cols, rows: size.rows,
                                      transcript: delta.messages, transcriptDropped: delta.dropped, transcriptStart: delta.start,
                                      transcriptAppend: delta.append,
                                      hasExited: hasExited, exitCode: exitCode, chatSource: transcript.source,
                                      agentOptions: transcript.options, turn: transcript.turn, terminalPrompt: chat ? terminalPrompt : nil)
    }

    func terminalResized() {
        let size = view.terminalDimensions
        mirrorModes.resize(columns: size.cols, rows: size.rows)
        outputRevision += 1
        scheduleTranscriptRefresh()
    }
    func terminalTitleChanged(_ title: String) { self.title = title }
    func terminalProcessEnded(exitCode: Int32?) {
        hasExited = true
        if let native {
            self.native = nil
            Task { await native.stop() }
        }
        agent = nil
        agentKind = nil
        genericAgent = nil
        agentStatus = nil
        subagents = []
        journalMonitor.attach(nil)
        self.exitCode = exitCode
        owner?.agentStopped(in: terminalID)
        if sshTerminal != nil, !isStopped, exitCode == SSHFailure.sshExitStatus { Task { await markSSHDisconnected() } }
    }
    func updateRepository(directory: String, branch: GitBranch?, divergentBranch: GitBranch?) {
        if currentDirectory != directory { currentDirectory = directory }
        if self.branch != branch { self.branch = branch }
        if self.divergentBranch != divergentBranch { self.divergentBranch = divergentBranch }
    }

    func updateAgent(_ process: AgentProcess?, generic: AgentDefinition? = nil, subagents: [Subagent]) -> Bool {
        if native != nil { return updateNativeAgent(attached: hasExited ? nil : process?.keepingTranscript(of: agent)) }
        let running = hasExited ? nil : process?.keepingTranscript(of: agent)
        let definition = running == nil && !hasExited ? generic : nil
        let children = running == nil ? [] : subagents
        let status: AgentStatus? = if let running {
            running.claudeStatus.flatMap(AgentStatus.init(claudeStatus:))
                ?? AgentStatus(screen: view.visibleLines, lastOutput: view.lastOutput)
        } else if let definition {
            AgentStatus(screen: view.visibleLines, lastOutput: view.lastOutput, additionalPrompts: definition.approvalPrompts)
        } else {
            nil
        }
        if running != nil || definition != nil { hadAgent = true }
        if genericAgent != definition { genericAgent = definition }
        let agentChanged = agent != running
        if agentChanged { agent = running }
        if agentKind != running?.agent { agentKind = running?.agent }
        if agentStatus != status { agentStatus = status }
        if self.subagents != children { self.subagents = children }
        updatePrompt()
        if running == nil || chatViewers > 0 || chatRelease != nil { journalMonitor.attach(running.flatMap(journal(of:))) }
        if agentChanged { scheduleTranscriptRefresh() }
        return owner?.recordAgent(terminalAgent, status: agentStatus, of: terminalID) ?? false
    }

    func stop() {
        isStopped = true
        environmentStart?.cancel()
        journalMonitor.attach(nil)
        if let native {
            self.native = nil
            Task { await native.stop() }
        }
        let process = view.process
        guard process.running else { return }
        if let containerTerminal, let target = EnvironmentRouting.shared.target(for: environmentID) {
            if let guest {
                let groups = guest.groups
                Self.signalGuest(groups, with: SIGHUP, in: target)
                Task {
                    try? await Task.sleep(for: .seconds(2))
                    Self.signalGuest(groups, with: SIGKILL, in: target)
                }
            } else {
                let launch = containerTerminal.launchID.uuidString
                Task {
                    await ContainerRuntimeLauncher.signal("HUP", key: ContainerLaunch.launchMarker, marker: launch, in: target)
                    try? await Task.sleep(for: .seconds(2))
                    await ContainerRuntimeLauncher.signal("KILL", key: ContainerLaunch.launchMarker, marker: launch, in: target)
                }
            }
        }
        let groups = Set([process.shellPid, tcgetpgrp(process.childfd)]).filter { $0 > 0 }
        groups.forEach { kill(-$0, SIGHUP) }
        process.terminate()
        Task {
            try? await Task.sleep(for: .seconds(2))
            guard process.running else { return }
            groups.forEach { kill(-$0, SIGKILL) }
        }
    }
}

extension TerminalSession {
    func startNative(_ runtime: any AgentRuntime, agent: ConversationAgent, resuming sessionID: String? = nil, prompt: String? = nil,
                     skippingPermissions: Bool = false, model: String? = nil, effort: String? = nil, mode: String? = nil, directory: String? = nil) async throws {
        guard native == nil, !hasExited else { throw WorkspaceError(message: String(localized: "An agent is already running in this terminal.")) }
        let session = AgentRuntimeSession(agent: agent, runtime: runtime, directory: directory ?? path)
        session.changed = { [weak self] session in self?.nativeChanged(session) }
        nativeFlush?.cancel()
        nativeFlush = nil
        nativeGate = ChangeGate()
        native = session
        journalMonitor.attach(nil)
        nativeChanged(session)
        do {
            try await session.start(resuming: sessionID, prompt: prompt, skippingPermissions: skippingPermissions, model: model, effort: effort, mode: mode)
        } catch {
            if sessionID == nil, !session.isStarted {
                await endNative()
                let detail = error.localizedDescription.replacingOccurrences(of: "\n", with: "\r\n")
                view.feed(text: "\r\n\u{1b}[1m" + String(localized: "Couldn’t start \(agent.title)") + "\u{1b}[0m\r\n" + detail + "\r\n")
            }
            throw error
        }
    }

    func interrupt(from origin: InputOrigin) async throws {
        guard let native else {
            try await send(Data([27]), from: origin)
            return
        }
        try await native.interrupt()
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        guard let native else { throw AgentRuntimeError.unknownApproval }
        try await native.respond(to: approvalID, with: response)
    }

    func setAgentOptions(model: String?, effort: String?) async throws {
        guard let native else { throw WorkspaceError(message: String(localized: "No agent is running in this terminal.")) }
        try await native.setOptions(model: model, effort: effort)
    }

    func setAgentMode(_ mode: String) async throws {
        guard let native else { throw WorkspaceError(message: String(localized: "No agent is running in this terminal.")) }
        try await native.setMode(mode)
    }

    func performPanel(_ request: AgentPanelRequest) async throws {
        guard let native else { throw WorkspaceError(message: String(localized: "No agent is running in this terminal.")) }
        try await native.performPanel(request)
    }

    func closePanel(_ id: String) {
        native?.closePanel(id)
    }

    var attachesNativeTerminal: Bool {
        native?.capabilities.contains(.liveAttach) == true
    }

    func attachNativeTerminal() async throws {
        guard let native, attachesNativeTerminal, native.isLive, agent == nil, !isLaunchingAgent, isShellInForeground else { return }
        isLaunchingAgent = true
        defer { isLaunchingAgent = false }
        guard let terminal = await native.terminal(), self.native === native, isShellInForeground else { return }
        let command = try TerminalAttachScript.make(command: terminal.command, environment: terminal.environment, in: attachLocation)
        defer { command.script.map(Self.removeLater) }
        try await send(Data(("\u{15}" + command.line + "\r").utf8), from: .local)
        try await waitForForegroundCommand()
    }

    func continueInTerminal() async throws {
        guard let native else { return }
        guard !native.turn.isBusy else {
            throw WorkspaceError(message: String(localized: "\(native.agent.title) is working or waiting for your answer in Chat. Wait for the turn to end or interrupt it, then continue in Terminal."))
        }
        guard isShellInForeground, !isLaunchingAgent else {
            throw WorkspaceError(message: String(localized: "The terminal isn’t at the shell prompt. Finish the current command before continuing in Terminal."))
        }
        isLaunchingAgent = true
        defer { isLaunchingAgent = false }
        try await resumeInTerminal(native.resume?.inTerminal)
    }

    func relaunchWithRuntime() async throws {
        guard case .ready(let resume, let directory) = runtimeRelaunch, !isLaunchingAgent else { return }
        guard agentStatus?.acceptsCommands ?? true else {
            throw WorkspaceError(message: String(localized: "\(resume.agent.title) is working or waiting for your answer. Wait for the turn to end or interrupt it, then relaunch it with the SDK."))
        }
        guard let runtime = owner?.nativeRuntime(for: resume.agent, in: environmentID, accountDirectory: resume.accountDirectory) else {
            if !AgentRuntimes.supports(resume.agent, in: environmentID) {
                throw WorkspaceError(message: String(localized: "\(resume.agent.title) can’t run with the SDK inside an environment yet."))
            }
            throw WorkspaceError(message: String(localized: "Turn on \(resume.agent.title) in Settings → Agents → Native Runtime to relaunch it with the SDK."))
        }
        guard let process = agent, let target = foregroundAgent(process) else {
            throw WorkspaceError(message: String(localized: "\(resume.agent.title) isn’t the program in the foreground of the terminal, so it wasn’t relaunched. Bring it back to the foreground, then try again."))
        }
        isLaunchingAgent = true
        relaunchingAgent = resume.agent
        defer {
            isLaunchingAgent = false
            relaunchingAgent = nil
        }
        try await stop(target, of: process)
        if agent != nil { agent = nil }
        do {
            try await startNative(runtime, agent: resume.agent, resuming: resume.sessionID, skippingPermissions: resume.skipsPermissions,
                                  model: resume.model, effort: resume.effort, mode: resume.mode, directory: directory)
        } catch {
            try? await resumeInTerminal(resume.inTerminal)
            throw error
        }
    }

    private func resumeInTerminal(_ resume: AgentResume?) async throws {
        await endNative()
        guard let resume, let command = resume.command, isShellInForeground else { return }
        self.resume = resume
        try await send(Data(("\u{15}" + command.map(TerminalAttachScript.shellQuoted).joined(separator: " ") + "\r").utf8), from: .local)
        try await waitForForegroundCommand()
    }

    private func foregroundAgent(_ process: AgentProcess) -> ForegroundAgent? {
        guard !hasExited else { return nil }
        if isInContainer {
            guard let guest else { return nil }
            return ForegroundAgent(pid: process.pid, shellPID: guest.root, probe: probe(process))
        }
        return ForegroundAgent(pid: process.pid, shellPID: view.process.shellPid, probe: probe(process))
    }

    private func probe(_ process: AgentProcess) -> ForegroundAgent.Probe {
        if isInContainer {
            let guest = guest
            return ForegroundAgent.Probe(agentGroup: guest.flatMap { process.processGroup(in: $0.table) },
                                         foregroundGroup: guest?.foregroundGroup ?? 0, generatesSignals: false)
        }
        let terminal = view.process.childfd
        var attributes = termios()
        let generatesSignals = tcgetattr(terminal, &attributes) != 0 || attributes.c_lflag & tcflag_t(ISIG) != 0
        return ForegroundAgent.Probe(agentGroup: process.processGroup, foregroundGroup: tcgetpgrp(terminal), generatesSignals: generatesSignals)
    }

    private func stop(_ target: ForegroundAgent, of process: AgentProcess) async throws {
        for _ in 0..<3 where !hasExited && target.acceptsInterrupt(probe(process)) {
            deliver([3][...], from: .local)
            try await Task.sleep(for: .milliseconds(250))
        }
        if try await waitForExit(of: target, process, upTo: .seconds(3)) { return }
        signal(target, of: process, with: SIGTERM)
        if try await waitForExit(of: target, process, upTo: .seconds(2)) { return }
        signal(target, of: process, with: SIGKILL)
        guard try await waitForExit(of: target, process, upTo: .seconds(1)) else {
            throw WorkspaceError(message: String(localized: "The agent didn’t stop in the terminal, so it wasn’t relaunched."))
        }
    }

    private func waitForExit(of target: ForegroundAgent, _ process: AgentProcess, upTo limit: Duration) async throws -> Bool {
        let deadline = ContinuousClock.now + limit
        while target.isRunning(probe(process)), !hasExited, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        return !target.isRunning(probe(process))
    }

    private func signal(_ target: ForegroundAgent, of process: AgentProcess, with signal: Int32) {
        guard target.isRunning(probe(process)) else { return }
        if isInContainer {
            if let environment = EnvironmentRouting.shared.target(for: environmentID) { Self.signalGuest([target.group], with: signal, in: environment) }
            return
        }
        kill(-target.group, signal)
    }

    private func endNative(notice: String? = nil) async {
        guard let native else { return }
        self.native = nil
        await native.stop()
        transcript.useTerminal()
        if let notice { nativeExitNotice = notice }
        if agentKind != nil { agentKind = nil }
        if agentStatus != nil { agentStatus = nil }
        owner?.nativeAgentChanged(terminalAgent, status: agentStatus, of: terminalID)
    }

    func dismissNativeExitNotice() {
        nativeExitNotice = nil
    }

    private func nativeChanged(_ session: AgentRuntimeSession) {
        guard native === session, !session.isStopped else { return }
        if session.hasLostAttachedTerminal {
            Task { [weak self] in await self?.endNative(notice: session.transcript.exitError ?? String(localized: "The agent stopped.")) }
        }
        if nativeGate.isUrgent(session.transcript.turn) || session.hasLostAttachedTerminal {
            nativeFlush?.cancel()
            flushNative(session)
        } else if nativeFlush == nil {
            nativeFlush = Task { [weak self, weak session] in
                do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                guard let self, let session else { return }
                nativeFlush = nil
                guard native === session, !session.isStopped else { return }
                flushNative(session)
            }
        }
    }

    private func flushNative(_ session: AgentRuntimeSession) {
        nativeFlush = nil
        let state = session.transcript
        transcript.useRuntime(session.source, messages: state.messages, turn: state.turn,
                              options: state.options.resolved(defaults: AgentOptionsReport()))
        _ = updateNativeAgent(attached: agent)
    }

    private func updateNativeAgent(attached process: AgentProcess?) -> Bool {
        guard let native else { return false }
        if agent != process { agent = process }
        if process != nil { hadAgent = true }
        journalMonitor.attach(nil)
        if !subagents.isEmpty { subagents = [] }
        if agentKind != native.agent { agentKind = native.agent }
        if genericAgent != nil { genericAgent = nil }
        if agentStatus != native.status { agentStatus = native.status }
        return owner?.nativeAgentChanged(terminalAgent, status: agentStatus, of: terminalID) ?? false
    }

    private static func removeLater(_ url: URL) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(30))
            try? FileManager.default.removeItem(at: url)
        }
    }
}

extension TerminalSession {
    private var attachLocation: TerminalAttachScript.Location {
        guard isInContainer, let target = EnvironmentRouting.shared.target(for: environmentID) else { return .host }
        return .environment(hostHome: target.hostHome)
    }

    var guestDirectory: String? {
        guest?.hostDirectory
    }

    var agentPathMap: EnvironmentPathMap {
        guard isInContainer else { return .identity }
        return EnvironmentRouting.shared.target(for: environmentID)?.pathMap ?? .unreachable
    }

    fileprivate var agentJournal: AgentJournal? {
        agent.flatMap(journal(of:))
    }

    fileprivate func journal(of process: AgentProcess) -> AgentJournal? {
        guard let source = SessionChatSource(agent: process.agent), let transcriptPath = process.transcriptPath else { return nil }
        return AgentJournal(source: source, url: URL(fileURLWithPath: transcriptPath), sessionID: process.sessionID,
                            directory: process.directory, launchOptions: process.launchOptions, launchedAt: process.startedAt,
                            pathMap: agentPathMap)
    }

    func agentScan() -> AgentScan? {
        guard isInContainer else { return AgentScan(pid: view.process.shellPid, table: HostProcessTable(), homes: nil) }
        guard let guest, let target = EnvironmentRouting.shared.target(for: environmentID) else { return nil }
        return AgentScan(pid: guest.root, table: guest.table, homes: .environment(target))
    }

    fileprivate func startInEnvironment(_ terminal: ContainerLaunch.Terminal) {
        let id = environmentID
        guard !SSHTargets.shared.isSSH(id) else {
            startSSH(terminal)
            return
        }
        containerTerminal = terminal
        let name = EnvironmentRouting.shared.target(for: id)?.environment.name ?? String(localized: "the environment")
        environmentLaunch = .starting(name)
        view.feed(text: String(localized: "Starting \(name)…") + "\r\n")
        environmentStart = Task { [weak self] in
            do {
                for _ in 0..<50 where EnvironmentRouting.shared.target(for: id) == nil { try await Task.sleep(for: .milliseconds(100)) }
                try await EnvironmentRouting.shared.ensureRunning(id)
                try Task.checkCancellation()
                guard let target = EnvironmentRouting.shared.target(for: id) else { throw EnvironmentRoutingError.unavailable(name) }
                let invocation = try ContainerLaunch.invocation(terminal, target: target)
                self?.startContainerProcess(invocation)
            } catch is CancellationError where Task.isCancelled {
                return
            } catch is CancellationError {
                self?.environmentFailed(EnvironmentLifecycleError.cancelled)
            } catch {
                self?.environmentFailed(error)
            }
        }
    }

    private func startSSH(_ terminal: ContainerLaunch.Terminal) {
        let id = environmentID
        let launch = SSHTerminalLaunch(directory: terminal.hostDirectory, command: terminal.command, keepsShell: terminal.keepsShell,
                                       terminalID: terminal.terminalID, projectID: terminal.projectID, worktreeID: terminal.worktreeID)
        sshTerminal = launch
        disconnectedHost = nil
        let name = owner?.environmentName(id) ?? String(localized: "the host")
        environmentLaunch = .starting(name)
        view.feed(text: String(localized: "Connecting to \(name)…") + "\r\n")
        environmentStart = Task { [weak self] in
            do {
                try await EnvironmentRouting.shared.ensureRunning(id)
                try Task.checkCancellation()
                guard let target = SSHTargets.shared.target(for: id) else { throw SSHFailure.disconnected(host: name) }
                let homes = [EnvironmentDisk.home(for: id).path, EnvironmentRouting.shared.canonicalHome(of: id)]
                var resolved = launch
                resolved.directory = target.remoteDirectory(forHost: launch.directory, placeholderHomes: homes)
                let arguments = target.transport.arguments(running: resolved.remoteCommand(tmux: target.usesTmux), tty: true)
                let notice = target.usesTmux || SSHTerminalNotices.shared.hasShown(id) ? nil : SSHTerminalNotices.shared.markShown(id)
                self?.startContainerProcess(LoginShell.Invocation(executable: SSHTransport.executable.path, arguments: arguments), notice: notice)
            } catch is CancellationError where Task.isCancelled {
                return
            } catch is CancellationError {
                self?.environmentFailed(EnvironmentLifecycleError.cancelled)
            } catch {
                self?.environmentFailed(error)
            }
        }
    }

    private func markSSHDisconnected() async {
        let id = environmentID
        guard await owner?.confirmSSHLost(id) ?? true else { return }
        let host = owner?.environmentName(id) ?? String(localized: "the host")
        disconnectedHost = host
        environmentLaunch = .unavailable(SSHFailure.disconnected(host: host).localizedDescription)
        view.feed(text: "\r\n\u{1b}[1m" + String(localized: "Disconnected from \(host)") + "\u{1b}[0m\r\n"
                  + String(localized: "Reconnect to continue. The session keeps running on the host when tmux is installed there.") + "\r\n")
    }

    func closeRemoteSession() {
        guard sshTerminal != nil else { return }
        owner?.closeRemoteSession(terminalID, in: environmentID)
    }

    private func startContainerProcess(_ invocation: LoginShell.Invocation, notice: String? = nil) {
        environmentStart = nil
        guard !isStopped, !hasExited else { return }
        if !isRestored { view.feed(text: "\u{1b}[H\u{1b}[2J") }
        if let notice { view.feed(text: "\u{1b}[2m" + notice.replacingOccurrences(of: "\n", with: "\r\n") + "\u{1b}[0m\r\n") }
        let environment = ContainerLaunch.hostEnvironment().map { "\($0.key)=\($0.value)" }
        view.process.startProcess(executable: invocation.executable, args: invocation.arguments, environment: environment, currentDirectory: path)
        guard view.process.running else {
            environmentFailed(WorkspaceError(message: String(localized: "Couldn’t start the terminal.")))
            return
        }
        _ = fcntl(view.process.childfd, F_SETFD, FD_CLOEXEC)
        hasStarted = true
        environmentLaunch = .running
        owner?.environmentTerminalsChanged()
    }

    private func environmentFailed(_ error: Error) {
        environmentStart = nil
        guard !isStopped, !hasExited else { return }
        let detail = error.localizedDescription.replacingOccurrences(of: "\n", with: "\r\n")
        environmentLaunch = .unavailable(error.localizedDescription)
        hasExited = true
        view.feed(text: "\r\n\u{1b}[1m" + String(localized: "Environment unavailable") + "\u{1b}[0m\r\n" + detail + "\r\n")
    }

    fileprivate static func signalGuest(_ groups: Set<Int32>, with signal: Int32, in target: EnvironmentTarget) {
        let commands = groups.sorted().compactMap { ContainerLaunch.signal(signal, group: $0, target: target) }
        guard !commands.isEmpty else { return }
        Task {
            for command in commands { _ = try? await target.engine.run(command, timeout: 5) }
        }
    }
}

struct AgentScan: Sendable {
    let pid: Int32
    let table: any ProcessTable
    let homes: AgentHomes?
}

@MainActor @Observable final class TerminalSessions {
    @MainActor @Observable final class BranchState {
        var branch: GitBranch?

        init(branch: GitBranch?) { self.branch = branch }
    }

    private var entries: [UUID: TerminalSession] = [:]
    var environment: [String: String] = [:]
    @ObservationIgnored var environmentNames: (UUID) -> String? = { _ in nil }
    @ObservationIgnored var onSSHConnectionLost: (UUID) async -> Bool = { _ in true }
    @ObservationIgnored var onCloseRemoteSession: (UUID, UUID) -> Void = { _, _ in }
    @ObservationIgnored private var branchesByPath: [String: GitBranch] = [:]
    @ObservationIgnored private var branchStates: [String: BranchState] = [:]
    private(set) var runningAgents: [UUID: TerminalAgent] = [:]
    private(set) var agentStatuses: [UUID: AgentStatus] = [:]
    @ObservationIgnored weak var delegate: TerminalSessionsDelegate?
    @ObservationIgnored private var refreshingRepositories = false
    @ObservationIgnored private var refreshingAgents = false
    @ObservationIgnored private var agentWatchers = 0
    @ObservationIgnored private var backgroundAgentWatchers = 0
    @ObservationIgnored private var agentPolling: Task<Void, Never>?
    @ObservationIgnored private let subagentCatalog = ClaudeSubagents()
    @ObservationIgnored private var remoteGrids: [UUID: RemoteGridRequests] = [:]
    @ObservationIgnored var makeNativeRuntime: @MainActor (ConversationAgent, UUID, String?) -> (any AgentRuntime)? = { _, _, _ in nil }
    @ObservationIgnored var activeAccount: @MainActor (ConversationAgent, UUID) -> String? = { _, _ in nil }
    @ObservationIgnored var accountProblem: @MainActor (ConversationAgent, String?) -> String? = { _, _ in nil }
    @ObservationIgnored var reportProblem: @MainActor (String) -> Void = { _ in }

    @ObservationIgnored var customAgents: @MainActor () -> [AgentDefinition] = { [] }
    @ObservationIgnored private var agentMatcher = AgentMatcher.catalog

    @ObservationIgnored var skipsNativePermissions: @MainActor () -> Bool = { false }
    @ObservationIgnored var scrollbackSettings: @MainActor () -> ScrollbackRestoration = { .disabled }
    @ObservationIgnored var scrollbackOwners: @MainActor () -> Set<UUID> = { [] }
    @ObservationIgnored var scrollbackFailed: @MainActor (String) -> Void = { _ in }
    @ObservationIgnored let scrollbackStore = TerminalScrollbackStore(directory: WorkspaceDisk.applicationDirectory.appendingPathComponent("Scrollback", isDirectory: true))
    @ObservationIgnored private var savedScrollbackRevisions: [UUID: Int] = [:]
    @ObservationIgnored private var scrollbackSave: Task<Void, Error>?
    @ObservationIgnored private var lastScrollbackError: String?
    @ObservationIgnored private var isSavingInBackground = false

    func launchAccount(for agent: ConversationAgent, in environmentID: UUID) throws -> String? {
        let directory = activeAccount(agent, environmentID)
        try requireUsableAccount(directory, for: agent)
        return directory
    }

    func requireUsableAccount(forCommand command: [String], in environmentID: UUID) throws {
        guard let agent = ConversationAgent.launched(by: command), !ConversationAgent.resumes(command) else { return }
        _ = try launchAccount(for: agent, in: environmentID)
    }

    func requireUsableAccount(_ directory: String?, for agent: ConversationAgent) throws {
        if let problem = accountProblem(agent, directory) { throw WorkspaceError(message: problem) }
    }

    func nativeRuntime(for agent: ConversationAgent, in environmentID: UUID) -> (any AgentRuntime)? {
        do { return makeNativeRuntime(agent, environmentID, try launchAccount(for: agent, in: environmentID)) }
        catch {
            reportProblem(error.localizedDescription)
            return nil
        }
    }

    func nativeRuntime(for agent: ConversationAgent, in environmentID: UUID, accountDirectory: String?) -> (any AgentRuntime)? {
        do { try requireUsableAccount(accountDirectory, for: agent) }
        catch {
            reportProblem(error.localizedDescription)
            return nil
        }
        return makeNativeRuntime(agent, environmentID, accountDirectory)
    }

    func accountCommand(_ command: [String], in environmentID: UUID) -> [String] {
        guard let agent = ConversationAgent.launched(by: command), !ConversationAgent.resumes(command) else { return command }
        do { return agent.command(command, inAccount: try launchAccount(for: agent, in: environmentID)) }
        catch {
            reportProblem(error.localizedDescription)
            return []
        }
    }

    func isUsing(accountDirectory: String) -> Bool {
        entries.values.contains { !$0.hasExited && ($0.native?.accountDirectory ?? $0.agent?.accountDirectory) == accountDirectory }
    }

    func branch(for terminalID: UUID, initialPath: String) -> GitBranch? {
        if let session = entries[terminalID] { return session.branch }
        return branch(at: initialPath)
    }

    func branch(at path: String) -> GitBranch? {
        if let state = branchStates[path] { return state.branch }
        let state = BranchState(branch: branchesByPath[path])
        branchStates[path] = state
        return state.branch
    }

    func refreshRepositories(worktreePaths: [String]) async {
        guard !refreshingRepositories else { return }
        refreshingRepositories = true
        defer { refreshingRepositories = false }
        let locations = entries.map { id, session in
            Location(id: id, identity: session.identity, pid: session.hasExited || session.isInContainer ? 0 : session.view.process.shellPid,
                     fallback: session.guestDirectory ?? session.currentDirectory, worktreePath: session.path)
        }
        let result = await Self.inspect(worktreePaths: worktreePaths, locations: locations)
        guard !Task.isCancelled else { return }
        branchesByPath = result.branches
        let currentPaths = Set(worktreePaths)
        branchStates = branchStates.filter { currentPaths.contains($0.key) }
        for (path, state) in branchStates where state.branch != result.branches[path] { state.branch = result.branches[path] }
        for value in result.sessions {
            guard let session = entries[value.id], session.identity == value.identity else { continue }
            session.updateRepository(directory: value.directory, branch: value.branch, divergentBranch: value.divergentBranch)
        }
    }

    private struct Location: Sendable {
        let id: UUID
        let identity: UUID
        let pid: Int32
        let fallback: String
        let worktreePath: String
    }

    private struct SessionRepository: Sendable {
        let id: UUID
        let identity: UUID
        let directory: String
        let branch: GitBranch?
        let divergentBranch: GitBranch?
    }

    private struct Inspection: Sendable {
        let branches: [String: GitBranch]
        let sessions: [SessionRepository]
    }

    @concurrent nonisolated private static func inspect(worktreePaths: [String], locations: [Location]) async -> Inspection {
        var cache: [String: GitRepository?] = [:]
        func repository(at path: String) -> GitRepository? {
            if let cached = cache[path] { return cached }
            let value = GitRepository.containing(path)
            cache[path] = .some(value)
            return value
        }
        var branches: [String: GitBranch] = [:]
        for path in Set(worktreePaths) { branches[path] = repository(at: path)?.branch }
        let sessions = locations.map { location in
            let directory = TerminalProcessDirectory.read(pid: location.pid) ?? location.fallback
            let current = repository(at: directory)
            return SessionRepository(id: location.id, identity: location.identity, directory: directory, branch: current?.branch,
                                     divergentBranch: current?.divergentBranch(from: repository(at: location.worktreePath)))
        }
        return Inspection(branches: branches, sessions: sessions)
    }

    func watchAgents(inBackground: Bool = false) async {
        agentWatchers += 1
        if inBackground { backgroundAgentWatchers += 1 }
        if agentWatchers == 1 {
            agentPolling = Task(priority: .utility) { [weak self] in await self?.pollAgents() }
        }
        await Task.waitUntilCancelled()
        agentWatchers -= 1
        if inBackground { backgroundAgentWatchers -= 1 }
        guard agentWatchers == 0 else { return }
        agentPolling?.cancel()
        agentPolling = nil
    }

    private func pollAgents() async {
        while !Task.isCancelled {
            await refreshAgents()
            do { try await Task.sleep(for: .seconds(agentWatchers > backgroundAgentWatchers ? 1 : 3)) } catch { return }
        }
    }

    func refreshAgents() async {
        guard !refreshingAgents else { return }
        refreshingAgents = true
        defer { refreshingAgents = false }
        if entries.values.contains(where: \.isInContainer) { environmentTerminalsChanged() }
        var unknown: Set<UUID> = []
        let shells = entries.compactMap { id, session -> (id: UUID, identity: UUID, scan: AgentScan, directory: String, previous: AgentProcess?)? in
            guard !session.hasExited else { return nil }
            guard let scan = session.agentScan() else {
                unknown.insert(session.identity)
                return nil
            }
            return (id: id, identity: session.identity, scan: scan, directory: session.currentDirectory, previous: session.agent)
        }
        let catalog = subagentCatalog
        let custom = customAgents()
        if custom != agentMatcher.custom { agentMatcher = AgentMatcher(custom: custom) }
        let matcher = agentMatcher
        let found = await Task.detached(priority: .utility) {
            let now = Date.now
            var result: [UUID: (process: AgentProcess?, generic: AgentDefinition?, subagents: [Subagent])] = [:]
            for shell in shells {
                switch AgentProcess.detect(under: shell.scan.pid, fallbackDirectory: shell.directory, previous: shell.previous,
                                           homes: shell.scan.homes, matcher: matcher, table: shell.scan.table) {
                case .integrated(let process):
                    result[shell.identity] = (process, nil, await catalog.list(of: process.keepingTranscript(of: shell.previous),
                                                                              pathMap: shell.scan.table.pathMap, now: now))
                case .generic(let definition): result[shell.identity] = (nil, definition, [])
                case nil: continue
                }
            }
            return result
        }.value
        guard !Task.isCancelled else { return }
        let changes = entries.values.map { session in
            guard !unknown.contains(session.identity) else {
                return session.updateAgent(session.agent, generic: session.genericAgent, subagents: session.subagents)
            }
            let agent = found[session.identity]
            return session.updateAgent(agent?.process, generic: agent?.generic, subagents: agent?.subagents ?? [])
        }
        if changes.contains(true) { delegate?.terminalSessionsDidChangeAgents() }
        delegate?.terminalSessionsDidRefreshAgents()
    }

    fileprivate func recordAgent(_ agent: TerminalAgent?, status: AgentStatus?, of id: UUID) -> Bool {
        guard runningAgents[id] != agent || agentStatuses[id] != status else { return false }
        if runningAgents[id] != agent { runningAgents[id] = agent }
        if agentStatuses[id] != status { agentStatuses[id] = status }
        return true
    }

    @discardableResult fileprivate func nativeAgentChanged(_ agent: TerminalAgent?, status: AgentStatus?, of id: UUID) -> Bool {
        guard recordAgent(agent, status: status, of: id) else { return false }
        delegate?.terminalSessionsDidChangeAgents()
        return true
    }

    fileprivate func agentStopped(in id: UUID) {
        if recordAgent(nil, status: nil, of: id) { delegate?.terminalSessionsDidChangeAgents() }
        if entries[id]?.isInContainer == true { environmentTerminalsChanged() }
    }

    fileprivate func environmentTerminalsChanged() {
        let running = Set(entries.values.filter { $0.isInContainer && $0.hasStarted && !$0.hasExited }.map(\.environmentID))
        ContainerProcessProbes.shared.retain(running.compactMap(EnvironmentRouting.shared.target(for:)))
    }

    func agentResumes() -> [UUID: AgentResume?] {
        entries.reduce(into: [:]) { result, entry in
            let session = entry.value
            let resume: AgentResume?
            if let native = session.native {
                guard let found = native.resume else { return }
                resume = found
            } else if let agent = session.agent {
                guard let found = agent.resume ?? session.resume.flatMap({ $0.agent == agent.agent ? $0 : nil }) else {
                    if session.resume != nil { result.updateValue(nil, forKey: entry.key) }
                    session.resume = nil
                    return
                }
                resume = found
            } else if session.relaunchingAgent != nil {
                return
            } else if session.hasEndedAgent {
                resume = nil
            } else { return }
            session.resume = resume
            result.updateValue(resume, forKey: entry.key)
        }
    }

    func conversationTitles() async -> [UUID: String] {
        let natives = entries.compactMapValues(\.native)
        let processes = entries.compactMapValues(\.agent).filter { natives[$0.key] == nil }
        let generics = entries.compactMapValues { $0.native == nil && $0.agent == nil ? $0.genericAgent?.name : nil }
        guard !processes.isEmpty || !natives.isEmpty || !generics.isEmpty else { return [:] }
        var conversations: [String: [AgentConversation]] = [:]
        for directory in Set(processes.values.map(\.directory) + natives.values.map(\.directory)) {
            conversations[directory] = await ConversationIndex.index(forHostPath: directory).conversations(at: directory)
        }
        var titles = AgentProcess.titles(for: processes, conversations: conversations)
        titles.merge(generics) { current, _ in current }
        for (id, native) in natives {
            guard let sessionID = native.sessionID,
                  let found = conversations[native.directory]?.first(where: { $0.agent == native.agent && $0.sessionID == sessionID }) else { continue }
            titles[id] = found.title
        }
        let unresolved = processes.filter { titles[$0.key] == nil && $0.value.transcriptPath != nil }
        guard !unresolved.isEmpty else { return titles }
        let pathMaps = unresolved.keys.reduce(into: [UUID: EnvironmentPathMap]()) { maps, id in maps[id] = entries[id]?.agentPathMap }
        return await Task.detached(priority: .utility) {
            unresolved.reduce(into: titles) { result, entry in
                result[entry.key] = entry.value.transcriptTitle(pathMap: pathMaps[entry.key] ?? .unreachable)
            }
        }.value
    }

    var hasScrollbackToSave: Bool {
        scrollbackSettings().isEnabled && entries.contains { $0.value.keepsScrollback && $0.value.outputRevision != (savedScrollbackRevisions[$0.key] ?? 0) }
    }

    func saveScrollbacks() async throws {
        let previous = scrollbackSave
        let task = Task {
            _ = try? await previous?.value
            try await writeScrollbacks()
        }
        scrollbackSave = task
        try await task.value
    }

    func saveScrollbacks(upTo limit: Duration) async throws {
        let (finished, continuation) = AsyncStream<Result<Void, any Error>?>.makeStream()
        Task {
            do { try await saveScrollbacks(); continuation.yield(.success(())) } catch { continuation.yield(.failure(error)) }
        }
        let timeout = Task {
            try? await Task.sleep(for: limit)
            continuation.yield(nil)
        }
        defer { timeout.cancel() }
        for await result in finished {
            switch result {
            case .success?: return
            case .failure(let error)?: throw error
            case nil:
                Logger(subsystem: "ch.jordanchap.heka", category: "scrollback").error("Quitting without waiting for the terminal content to be saved")
                return
            }
        }
    }

    func saveScrollbacksInBackground() {
        guard scrollbackSettings().isEnabled, !isSavingInBackground else { return }
        isSavingInBackground = true
        Task {
            defer { isSavingInBackground = false }
            do {
                try await saveScrollbacks()
                lastScrollbackError = nil
            } catch {
                let message = error.localizedDescription
                guard message != lastScrollbackError else { return }
                lastScrollbackError = message
                scrollbackFailed(message)
            }
        }
    }

    func discardScrollbacks() {
        savedScrollbackRevisions = [:]
        let store = scrollbackStore
        Task { await store.deleteAll() }
    }

    private func writeScrollbacks() async throws {
        let settings = scrollbackSettings()
        guard settings.isEnabled else { return }
        var jobs: [TerminalScrollbackJob] = []
        var removing: [UUID] = []
        for (id, session) in entries {
            if !session.keepsScrollback {
                removing.append(id)
                savedScrollbackRevisions[id] = nil
            } else if session.outputRevision != (savedScrollbackRevisions[id] ?? 0) {
                jobs.append(TerminalScrollbackJob(id: id, revision: session.outputRevision, capture: TerminalScrollbackCapture(view: session.view)))
            }
        }
        let outcome = await scrollbackStore.persist(jobs, lines: settings.keptLines, removing: removing,
                                                    keeping: scrollbackOwners().union(entries.keys),
                                                    restored: Set(entries.filter { $0.value.isRestoredFromDisk }.keys))
        for (id, revision) in outcome.saved {
            if entries[id] == nil { scrollbackStore.delete(id) } else { savedScrollbackRevisions[id] = revision }
        }
        if !scrollbackSettings().isEnabled { discardScrollbacks() }
        if let error = outcome.firstError { throw error }
    }

    var runningCount: Int { entries.values.filter { !$0.hasExited }.count }
    var hasSessions: Bool { !entries.isEmpty }
    var runningWorkspaceCount: Int { entries.values.filter { !$0.isFloating && !$0.hasExited }.count }

    func session(_ id: UUID) -> TerminalSession? { entries[id] }
    func subagent(_ id: UUID?) -> SubagentSelection? {
        guard let id else { return nil }
        return entries.lazy.compactMap { terminalID, session in
            session.subagents.first { $0.id == id }.map { SubagentSelection(terminalID: terminalID, subagent: $0) }
        }.first
    }
    func isRunning(_ id: UUID) -> Bool { entries[id]?.hasExited == false }
    @discardableResult func start(_ context: TerminalContext, command: [String] = []) -> TerminalSession {
        if let session = entries[context.terminal.id] { return session }
        var saved = command.isEmpty ? context.terminal.resume : nil
        if let candidate = saved {
            do { try requireUsableAccount(candidate.accountDirectory, for: candidate.agent) }
            catch {
                reportProblem(error.localizedDescription)
                saved = nil
            }
        }
        let runtime = saved.flatMap { $0.isNative ? nativeRuntime(for: $0.agent, in: context.environmentID, accountDirectory: $0.accountDirectory) : nil }
        let resume = runtime == nil ? saved.map(\.inTerminal).flatMap { $0.command == nil ? nil : $0 } : saved
        let scrollback = scrollbackSettings()
        let restoring = command.isEmpty && saved == nil && scrollback.isEnabled && !SSHTargets.shared.isSSH(context.environmentID) ? scrollbackStore.load(context.terminal.id) : nil
        let session = TerminalSession(context: context, command: runtime == nil ? resume?.command ?? accountCommand(command, in: context.environmentID) : [],
                                      keepsShell: runtime == nil && resume != nil, environment: environment,
                                      scrollbackLines: scrollback.isEnabled ? scrollback.keptLines : nil, restoring: restoring, owner: self)
        if restoring != nil { savedScrollbackRevisions[session.terminalID] = session.outputRevision }
        session.resume = resume
        session.owner = self
        entries[session.terminalID] = session
        updateRemoteGrid(of: session.terminalID) { _ in }
        if let runtime, let resume {
            Task {
                try? await session.startNative(runtime, agent: resume.agent, resuming: resume.sessionID, skippingPermissions: resume.skipsPermissions,
                                               model: resume.model, effort: resume.effort, mode: resume.mode, directory: resume.directory.flatMap(Self.existingDirectory))
            }
        }
        return session
    }
    private static func existingDirectory(_ path: String) -> String? {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue ? path : nil
    }

    func environmentName(_ id: UUID) -> String? { environmentNames(id) }

    func confirmSSHLost(_ id: UUID) async -> Bool { await onSSHConnectionLost(id) }

    func closeRemoteSession(_ terminalID: UUID, in environmentID: UUID) { onCloseRemoteSession(terminalID, environmentID) }

    func close(_ id: UUID, keepingRemoteSession: Bool = false) {
        guard let session = entries.removeValue(forKey: id) else { return }
        if !keepingRemoteSession { session.closeRemoteSession() }
        session.owner = nil
        session.stop()
        savedScrollbackRevisions[id] = nil
        scrollbackStore.delete(id)
        agentStopped(in: id)
        if session.isInContainer { environmentTerminalsChanged() }
    }
    func closeFloatingTerminals(in environmentID: UUID) {
        for (id, session) in entries where session.isFloating && session.environmentID == environmentID { close(id) }
    }
    func stopNativeRuntimes(upTo limit: Duration = .seconds(10)) async {
        let natives = entries.values.compactMap(\.native)
        guard !natives.isEmpty else { return }
        let (finished, signal) = AsyncStream<Void>.makeStream()
        Task {
            await withTaskGroup(of: Void.self) { group in
                for native in natives { group.addTask { await native.stop() } }
            }
            signal.finish()
        }
        Task {
            try? await Task.sleep(for: limit)
            signal.finish()
        }
        for await _ in finished {}
    }

    var liveNativeConversationIDs: Set<String> {
        Set(entries.values.compactMap(\.native).filter { !$0.isStopped }.compactMap(\.conversationID))
    }

    func markingNativeSessions(_ conversations: [AgentConversation]) -> [AgentConversation] {
        let live = liveNativeConversationIDs
        guard !live.isEmpty else { return conversations }
        return conversations.map { conversation in
            var conversation = conversation
            if live.contains(conversation.id) { conversation.isRunning = true }
            return conversation
        }
    }

    func stopAll() {
        for session in entries.values {
            session.owner = nil
            session.stop()
        }
        entries.removeAll()
        remoteGrids.removeAll()
        environmentTerminalsChanged()
        guard !runningAgents.isEmpty || !agentStatuses.isEmpty else { return }
        runningAgents = [:]
        agentStatuses = [:]
        delegate?.terminalSessionsDidChangeAgents()
    }

    func takeBackGrid(of terminal: UUID) {
        updateRemoteGrid(of: terminal) { $0.takeBack() }
    }

    func requestGrid(_ size: TerminalGridSize, for terminal: UUID, viewer: UUID) {
        updateRemoteGrid(of: terminal) { $0.request(size, by: viewer) }
    }

    func releaseGrid(of terminal: UUID, viewer: UUID) {
        updateRemoteGrid(of: terminal) { $0.withdraw(viewer) }
    }

    func receiveRemoteInput(_ data: Data, for terminal: UUID, viewer: UUID) {
        updateRemoteGrid(of: terminal) { $0.receive(data, from: viewer) }
    }

    private func updateRemoteGrid(of terminal: UUID, _ change: (inout RemoteGridRequests) -> Void) {
        var grids = remoteGrids[terminal] ?? RemoteGridRequests()
        change(&grids)
        remoteGrids[terminal] = grids.isEmpty ? nil : grids
        guard let session = entries[terminal], session.remoteGrid != grids.size else { return }
        session.remoteGrid = grids.size
    }
}

import AppKit
import SwiftTerm
import Observation

@MainActor @Observable final class TerminalSession: NSObject, TerminalProcessReceiver {
    enum InputOrigin: Sendable {
        case local
        case remote
    }

    let view: ActivityTerminalView
    private(set) var hasExited = false
    private(set) var exitCode: Int32?
    private(set) var title = ""
    let path: String
    let terminalID: UUID
    let isFloating: Bool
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
    @ObservationIgnored private var pendingWrite: Task<Void, Error>?

    private(set) var currentDirectory: String
    private(set) var branch: GitBranch?
    private(set) var divergentBranch: GitBranch?
    private(set) var agent: AgentProcess?
    private(set) var agentKind: ConversationAgent?
    private(set) var agentStatus: AgentStatus?
    private(set) var subagents: [Subagent] = []
    private(set) var native: AgentRuntimeSession?
    private(set) var nativeExitNotice: String?
    private(set) var relaunchingAgent: ConversationAgent?
    @ObservationIgnored private(set) var hadAgent = false
    @ObservationIgnored private(set) var hasStarted = false
    @ObservationIgnored var resume: AgentResume?
    @ObservationIgnored fileprivate weak var owner: TerminalSessions?
    fileprivate(set) var remoteGrid: TerminalGridSize? {
        didSet { view.remoteGrid = remoteGrid }
    }

    init(context: TerminalContext, command: [String], keepsShell: Bool = false, environment: [String: String]) {
        path = context.worktree.path
        terminalID = context.terminal.id
        isFloating = context.isFloating
        currentDirectory = context.worktree.path
        sessionShell = LoginShell.SessionShell(command: command, keepingShell: keepsShell)
        view = ActivityTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        super.init()
        view.receiver = self
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            hasExited = true
            view.feed(text: String(localized: "The folder is no longer accessible:") + "\r\n\(path)\r\n")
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

    var isNative: Bool { native != nil }
    var hasChatAgent: Bool { agent != nil || native != nil || relaunchingAgent != nil }

    var runtimeRelaunch: RuntimeRelaunch {
        RuntimeRelaunch(process: agent, options: transcript.options, isNative: isNative, hasExited: hasExited,
                        returnsToShell: sessionShell != .none, relaunching: relaunchingAgent)
    }

    var hasEndedAgent: Bool {
        guard hasStarted else { return false }
        return hasExited || hadAgent || (resume != nil && hasLeftResumeCommand)
    }

    private var hasLeftResumeCommand: Bool {
        LoginShell.hasLeftCommand(AgentProcess.arguments(of: view.process.shellPid))
    }

    func terminalReceived(_ slice: ArraySlice<UInt8>) {
        mirrorModes.append(slice)
        outputRevision += 1
        scheduleTranscriptRefresh()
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
        journalMonitor.attach(native == nil ? agent?.journal : nil)
        scheduleTranscriptRefresh()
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
        guard let journal = agent?.journal else {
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
        if native?.hasLostAttachedTerminal == true { await endNative(notice: native?.transcript.exitError) }
        guard self.agent == nil, native == nil, !isLaunchingAgent, isShellInForeground else {
            throw WorkspaceError(message: String(localized: "The terminal isn’t at the shell prompt. Finish the current command before launching an agent."))
        }
        isLaunchingAgent = true
        defer { isLaunchingAgent = false }
        if let runtime = owner?.nativeRuntime(for: agent) {
            try await startNative(runtime, agent: agent, skippingPermissions: skippingPermissions)
            return
        }
        let command = agent.launchCommand(skippingPermissions: skippingPermissions).joined(separator: " ")
        try await send(Data(("\u{15}" + command + "\r").utf8), from: origin)
        try await waitForForegroundCommand()
    }

    private var isShellInForeground: Bool {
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
                                      agentOptions: transcript.options, turn: transcript.turn)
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
        agentStatus = nil
        subagents = []
        journalMonitor.attach(nil)
        self.exitCode = exitCode
        owner?.agentStopped(in: terminalID)
    }
    func updateRepository(directory: String, branch: GitBranch?, divergentBranch: GitBranch?) {
        if currentDirectory != directory { currentDirectory = directory }
        if self.branch != branch { self.branch = branch }
        if self.divergentBranch != divergentBranch { self.divergentBranch = divergentBranch }
    }

    func updateAgent(_ process: AgentProcess?, subagents: [Subagent]) -> Bool {
        if native != nil { return updateNativeAgent(attached: hasExited ? nil : process?.keepingTranscript(of: agent)) }
        let running = hasExited ? nil : process?.keepingTranscript(of: agent)
        let children = running == nil ? [] : subagents
        let status = running.map { process in
            process.claudeStatus.flatMap(AgentStatus.init(claudeStatus:))
                ?? AgentStatus(screen: view.visibleLines, lastOutput: view.lastOutput)
        }
        if running != nil { hadAgent = true }
        let agentChanged = agent != running
        if agentChanged { agent = running }
        if agentKind != running?.agent { agentKind = running?.agent }
        if agentStatus != status { agentStatus = status }
        if self.subagents != children { self.subagents = children }
        if running == nil || chatViewers > 0 || chatRelease != nil { journalMonitor.attach(running?.journal) }
        if agentChanged { scheduleTranscriptRefresh() }
        return owner?.recordAgent(agentKind, status: agentStatus, of: terminalID) ?? false
    }

    func stop() {
        journalMonitor.attach(nil)
        if let native {
            self.native = nil
            Task { await native.stop() }
        }
        let process = view.process
        guard process.running else { return }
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
        native = session
        journalMonitor.attach(nil)
        nativeChanged(session)
        do {
            try await session.start(resuming: sessionID, prompt: prompt, skippingPermissions: skippingPermissions, model: model, effort: effort, mode: mode)
        } catch {
            if sessionID == nil, !session.isStarted { await endNative() }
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
        let command = try Self.shellCommand(terminal)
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
        guard let runtime = owner?.nativeRuntime(for: resume.agent) else {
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
        try await send(Data(("\u{15}" + command.joined(separator: " ") + "\r").utf8), from: .local)
        try await waitForForegroundCommand()
    }

    private func foregroundAgent(_ process: AgentProcess) -> ForegroundAgent? {
        guard !hasExited else { return nil }
        return ForegroundAgent(pid: process.pid, shellPID: view.process.shellPid, probe: probe(process))
    }

    private func probe(_ process: AgentProcess) -> ForegroundAgent.Probe {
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
        owner?.nativeAgentChanged(agentKind, status: agentStatus, of: terminalID)
    }

    func dismissNativeExitNotice() {
        nativeExitNotice = nil
    }

    private func nativeChanged(_ session: AgentRuntimeSession) {
        guard native === session, !session.isStopped else { return }
        if session.hasLostAttachedTerminal {
            Task { [weak self] in await self?.endNative(notice: session.transcript.exitError ?? String(localized: "The agent stopped.")) }
        }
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
        if agentStatus != native.status { agentStatus = native.status }
        return owner?.nativeAgentChanged(agentKind, status: agentStatus, of: terminalID) ?? false
    }

    private static func shellCommand(_ terminal: AgentRuntimeTerminal) throws -> (line: String, script: URL?) {
        let command = terminal.command.map(shellQuoted).joined(separator: " ")
        guard !terminal.environment.isEmpty else { return (command, nil) }
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("heka-attach-\(UUID().uuidString).sh")
        let exports = terminal.environment.sorted { $0.key < $1.key }.map { "export \($0.key)=\(shellQuoted($0.value))" }
        let body = (["rm -f -- \(shellQuoted(script.path))"] + exports + ["exec \(command)"]).joined(separator: "\n") + "\n"
        try writePrivately(body, to: script)
        return (" /bin/sh \(shellQuoted(script.path))", script)
    }

    private static func writePrivately(_ text: String, to url: URL) throws {
        let descriptor = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw WorkspaceError(message: String(localized: "Couldn’t prepare the agent’s terminal.")) }
        defer { Darwin.close(descriptor) }
        let bytes = Array(text.utf8)
        let written = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
        guard written == bytes.count else {
            unlink(url.path)
            throw WorkspaceError(message: String(localized: "Couldn’t prepare the agent’s terminal."))
        }
    }

    private static func removeLater(_ url: URL) {
        Task.detached(priority: .utility) {
            try? await Task.sleep(for: .seconds(30))
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func shellQuoted(_ word: String) -> String {
        guard word.isEmpty || word.contains(where: { !($0.isLetter || $0.isNumber || "-_./=:@%+,".contains($0)) }) else { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

@MainActor @Observable final class TerminalSessions {
    @MainActor @Observable final class BranchState {
        var branch: GitBranch?

        init(branch: GitBranch?) { self.branch = branch }
    }

    private var entries: [UUID: TerminalSession] = [:]
    var environment: [String: String] = [:]
    @ObservationIgnored private var branchesByPath: [String: GitBranch] = [:]
    @ObservationIgnored private var branchStates: [String: BranchState] = [:]
    private(set) var runningAgents: [UUID: ConversationAgent] = [:]
    private(set) var agentStatuses: [UUID: AgentStatus] = [:]
    @ObservationIgnored weak var delegate: TerminalSessionsDelegate?
    @ObservationIgnored private var refreshingRepositories = false
    @ObservationIgnored private var refreshingAgents = false
    @ObservationIgnored private var agentWatchers = 0
    @ObservationIgnored private var agentPolling: Task<Void, Never>?
    @ObservationIgnored private let subagentCatalog = ClaudeSubagents()
    @ObservationIgnored private var remoteGrids: [UUID: RemoteGridRequests] = [:]
    @ObservationIgnored var makeNativeRuntime: @MainActor (ConversationAgent) -> (any AgentRuntime)? = { _ in nil }

    @ObservationIgnored var skipsNativePermissions: @MainActor () -> Bool = { false }

    func nativeRuntime(for agent: ConversationAgent) -> (any AgentRuntime)? {
        makeNativeRuntime(agent)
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
            Location(id: id, identity: session.identity, pid: session.hasExited ? 0 : session.view.process.shellPid,
                     fallback: session.currentDirectory, worktreePath: session.path)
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

    func watchAgents() async {
        agentWatchers += 1
        if agentWatchers == 1 {
            agentPolling = Task(priority: .utility) { [weak self] in await self?.pollAgents() }
        }
        await Task.waitUntilCancelled()
        agentWatchers -= 1
        guard agentWatchers == 0 else { return }
        agentPolling?.cancel()
        agentPolling = nil
    }

    private func pollAgents() async {
        while !Task.isCancelled {
            await refreshAgents()
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }

    func refreshAgents() async {
        guard !refreshingAgents else { return }
        refreshingAgents = true
        defer { refreshingAgents = false }
        let shells = entries.compactMap { id, session in
            session.hasExited ? nil : (id: id, identity: session.identity, pid: session.view.process.shellPid,
                                       directory: session.currentDirectory, previous: session.agent)
        }
        let catalog = subagentCatalog
        let found = await Task.detached(priority: .utility) {
            let now = Date.now
            var result: [UUID: (process: AgentProcess, subagents: [Subagent])] = [:]
            for shell in shells {
                guard let process = AgentProcess.find(under: shell.pid, fallbackDirectory: shell.directory, previous: shell.previous) else { continue }
                result[shell.identity] = (process, await catalog.list(of: process.keepingTranscript(of: shell.previous), now: now))
            }
            return result
        }.value
        guard !Task.isCancelled else { return }
        let changes = entries.values.map { session in
            let agent = found[session.identity]
            return session.updateAgent(agent?.process, subagents: agent?.subagents ?? [])
        }
        if changes.contains(true) { delegate?.terminalSessionsDidChangeAgents() }
        delegate?.terminalSessionsDidRefreshAgents()
    }

    fileprivate func recordAgent(_ agent: ConversationAgent?, status: AgentStatus?, of id: UUID) -> Bool {
        guard runningAgents[id] != agent || agentStatuses[id] != status else { return false }
        if runningAgents[id] != agent { runningAgents[id] = agent }
        if agentStatuses[id] != status { agentStatuses[id] = status }
        return true
    }

    @discardableResult fileprivate func nativeAgentChanged(_ agent: ConversationAgent?, status: AgentStatus?, of id: UUID) -> Bool {
        guard recordAgent(agent, status: status, of: id) else { return false }
        delegate?.terminalSessionsDidChangeAgents()
        return true
    }

    fileprivate func agentStopped(in id: UUID) {
        if recordAgent(nil, status: nil, of: id) { delegate?.terminalSessionsDidChangeAgents() }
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
        guard !processes.isEmpty || !natives.isEmpty else { return [:] }
        var conversations: [String: [AgentConversation]] = [:]
        for directory in Set(processes.values.map(\.directory) + natives.values.map(\.directory)) {
            conversations[directory] = await ConversationIndex.shared.conversations(at: directory)
        }
        var titles = AgentProcess.titles(for: processes, conversations: conversations)
        for (id, native) in natives {
            guard let sessionID = native.sessionID,
                  let found = conversations[native.directory]?.first(where: { $0.agent == native.agent && $0.sessionID == sessionID }) else { continue }
            titles[id] = found.title
        }
        let unresolved = processes.filter { titles[$0.key] == nil && $0.value.transcriptPath != nil }
        guard !unresolved.isEmpty else { return titles }
        return await Task.detached(priority: .utility) {
            unresolved.reduce(into: titles) { result, entry in result[entry.key] = entry.value.transcriptTitle }
        }.value
    }

    var runningCount: Int { entries.values.filter { !$0.hasExited }.count }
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
        let saved = command.isEmpty ? context.terminal.resume : nil
        let runtime = saved.flatMap { $0.isNative ? nativeRuntime(for: $0.agent) : nil }
        let resume = runtime == nil ? saved.map(\.inTerminal).flatMap { $0.command == nil ? nil : $0 } : saved
        let session = TerminalSession(context: context, command: runtime == nil ? resume?.command ?? command : [],
                                      keepsShell: runtime == nil && resume != nil, environment: environment)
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

    func close(_ id: UUID) {
        guard let session = entries.removeValue(forKey: id) else { return }
        session.owner = nil
        session.stop()
        agentStopped(in: id)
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

private extension AgentProcess {
    var journal: AgentJournal? {
        guard let source = SessionChatSource(agent: agent), let transcriptPath else { return nil }
        return AgentJournal(source: source, url: URL(fileURLWithPath: transcriptPath), sessionID: sessionID,
                            directory: directory, launchOptions: launchOptions, launchedAt: startedAt)
    }
}

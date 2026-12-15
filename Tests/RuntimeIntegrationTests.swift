import Foundation
import Synchronization

final class FakeRuntime: AgentRuntime {
    struct Calls: Sendable {
        var starts: [AgentRuntimeStart] = []
        var sent: [String] = []
        var interrupts = 0
        var responses: [(String, AgentApprovalResponse)] = []
        var options: [(String?, String?)] = []
        var modes: [String] = []
        var stops = 0
        var stopsAfterStart = 0
        var startsFinished = 0
        var panelRequests: [AgentPanelRequest] = []
        var skillEnabled = true
    }

    let provider: SessionChatSource
    let capabilities: AgentRuntimeCapabilities
    let events: AsyncStream<AgentRuntimeEvent>
    let sessionID: String
    private let continuation: AsyncStream<AgentRuntimeEvent>.Continuation
    private let state = Mutex(Calls())
    private let pending = Mutex<Set<String>>([])
    private let startFailure: AgentRuntimeError?
    private let startDelay: Duration?

    init(provider: SessionChatSource = .codex, sessionID: String = "thread-1", capabilities: AgentRuntimeCapabilities = [],
         startFailure: AgentRuntimeError? = nil, startDelay: Duration? = nil) {
        self.provider = provider
        self.startDelay = startDelay
        self.sessionID = sessionID
        self.capabilities = capabilities
        self.startFailure = startFailure
        (events, continuation) = AsyncStream.makeStream()
    }

    var calls: Calls { state.withLock { $0 } }

    func emit(_ event: AgentRuntimeEvent) {
        if case .approvalRequested(let approval) = event { pending.withLock { _ = $0.insert(approval.id) } }
        if case .approvalResolved(let id) = event { pending.withLock { _ = $0.remove(id) } }
        continuation.yield(event)
    }

    func start(_ request: AgentRuntimeStart) async throws -> String {
        state.withLock { $0.starts.append(request) }
        if let startDelay { try? await Task.sleep(for: startDelay) }
        state.withLock { $0.startsFinished += 1 }
        if let startFailure { throw startFailure }
        continuation.yield(.sessionStarted(id: request.resume ?? sessionID))
        return request.resume ?? sessionID
    }

    func send(_ text: String) async throws {
        state.withLock { $0.sent.append(text) }
    }

    func interrupt() async throws {
        state.withLock { $0.interrupts += 1 }
    }

    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        guard pending.withLock({ $0.remove(approvalID) }) != nil else { throw AgentRuntimeError.unknownApproval }
        state.withLock { $0.responses.append((approvalID, response)) }
    }

    func setOptions(model: String?, effort: String?) async throws {
        state.withLock { $0.options.append((model, effort)) }
        if model == "broken" { throw AgentRuntimeError.protocolError("refused") }
        continuation.yield(.nativeOptions(NativeAgentOptions(models: FakeRuntime.models, model: model ?? "small", effort: effort)))
    }

    func setMode(_ id: String) async throws {
        state.withLock { $0.modes.append(id) }
        if id == "broken" { throw AgentRuntimeError.protocolError("refused") }
        continuation.yield(.nativeOptions(NativeAgentOptions(models: FakeRuntime.models, model: "small", modes: FakeRuntime.modes, mode: id)))
    }

    static let modes = [NativeAgentMode(id: "build", name: "Build", summary: "Edits", systemImage: "hammer"),
                        NativeAgentMode(id: "plan", name: "Plan", summary: "Plans", systemImage: "list.bullet.clipboard"),
                        NativeAgentMode(id: "broken", name: "Broken")]

    static let models = [NativeAgentModel(id: "small", name: "Small", efforts: ["low", "high"], defaultEffort: "low", isDefault: true),
                         NativeAgentModel(id: "large", name: "Large", efforts: ["high"]), NativeAgentModel(id: "broken", name: "Broken")]

    func openPanel(_ invocation: RuntimeSlashInvocation) async throws -> AgentPanel? {
        guard invocation.name == "skills" else { return nil }
        return Self.skillsPanel(enabled: state.withLock { $0.skillEnabled })
    }

    func performPanel(_ request: AgentPanelRequest) async throws -> AgentPanelOutcome {
        state.withLock { $0.panelRequests.append(request) }
        switch request.actionID {
        case "toggle":
            let enabled = state.withLock { calls in
                calls.skillEnabled.toggle()
                return calls.skillEnabled
            }
            return .panel(Self.skillsPanel(enabled: enabled))
        case "fail": throw AgentRuntimeError.protocolError("Skill not found")
        case "use": return .prompt("Use the skill \(request.itemID ?? "")")
        case "reload": return .close(notice: "Skills reloaded")
        case "rename": return .close(notice: "Renamed to \(request.input ?? "")")
        default: return .close(notice: nil)
        }
    }

    static func skillsPanel(enabled: Bool) -> AgentPanel {
        let item = AgentPanel.Item(id: "pr-stack", title: "pr-stack", subtitle: "Stack pull requests", badges: ["project"],
                                   state: enabled ? .on : .off, primaryAction: "toggle",
                                   actions: [AgentPanel.Action(id: "use", title: "Use"),
                                             AgentPanel.Action(id: "rename", title: "Rename", input: AgentPanel.Input(title: "New name")),
                                             AgentPanel.Action(id: "remove", title: "Remove", role: .destructive, confirmation: "Remove it?")])
        let other = AgentPanel.Item(id: "review", title: "review", badges: ["builtin"], state: .disabled)
        return AgentPanel(id: "skills", title: "Skills", isSearchable: true,
                          sections: [AgentPanel.Section(id: "all", title: "Skills", items: [item, other])],
                          actions: [AgentPanel.Action(id: "reload", title: "Reload")])
    }

    func terminal() async -> AgentRuntimeTerminal? {
        capabilities.contains(.liveAttach) ? AgentRuntimeTerminal(command: ["codex", "resume", sessionID]) : nil
    }

    func stop() async {
        state.withLock {
            $0.stops += 1
            if $0.startsFinished > 0 { $0.stopsAfterStart += 1 }
        }
        continuation.finish()
    }
}

@MainActor final class RuntimeChannel: SessionChannel {
    let terminalID = UUID()
    let session: AgentRuntimeSession

    init(session: AgentRuntimeSession) {
        self.session = session
    }

    func sendMessage(_ text: String) async throws { try await session.send(text) }
    func sendControl(_ data: Data) async throws {}
    func runCommand(_ command: AgentCommand) async throws { try await session.send(command.text) }
    func interrupt() async throws { try await session.interrupt() }
    func respond(to approvalID: String, with response: AgentApprovalResponse) async throws {
        try await session.respond(to: approvalID, with: response)
    }
    func setAgentOptions(model: String?, effort: String?) async throws { try await session.setOptions(model: model, effort: effort) }
    func setAgentMode(_ mode: String) async throws { try await session.setMode(mode) }
    func performPanel(_ request: AgentPanelRequest) async throws { try await session.performPanel(request) }
    func closePanel(_ id: String) async throws { session.closePanel(id) }
}

@main struct RuntimeIntegrationTests {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw Failure(description: "FAIL: " + message) }
    }

    @MainActor static func eventually(_ message: String, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw Failure(description: "FAIL: " + message)
    }

    static let command = AgentApproval(id: "approval-1", kind: .command, title: "Run a command", command: "touch x",
                                       decisions: [.allowOnce, .allowForSession, .deny], toolCallID: "call-1")
    static let question = AgentApproval(id: "question-1", kind: .question, title: "Pick a color", choices: ["Red", "Blue"],
                                        allowsFreeform: false, decisions: [.cancel])

    @MainActor static func main() async throws {
        try reducer()
        try persistence()
        try await sessionLifecycle()
        try await singleResolution()
        try await waitSemantics()
        try await twoSessionsInOneWorktree()
        try await startFailure()
        try idleEvent()
        try await bufferedInput()
        try await idleWait()
        try await stopDuringStart()
        try await lostAttachedTerminal()
        try await permissionsReachRuntime()
        try await nativeOptions()
        try await nativeMode()
        try panelReducer()
        try await panelSession()
        try await panelChat()
        print("PASS runtime integration")
    }

    static func reducer() throws {
        var transcript = AgentRuntimeTranscript()
        try require(transcript.turn.state == .idle && transcript.wait == .finished(nil, error: nil), "A new runtime transcript is idle")
        transcript.apply(.sessionStarted(id: "s1"))
        transcript.apply(.turnStarted(id: "t1"))
        transcript.apply(.userMessage(id: "u1", text: "Fix it"))
        transcript.apply(.assistantText(id: "a1", text: "Look"))
        transcript.apply(.assistantText(id: "a1", text: "Looking at the code"))
        transcript.apply(.reasoning(id: "r1", text: "think"))
        transcript.apply(.reasoning(id: "r1", text: "thinking"))
        let running = AgentRuntimeTool(id: "call-1", name: "Bash", summary: "ls", detail: "ls -la", output: nil, state: .running)
        transcript.apply(.tool(running))
        var finished = running
        finished.output = "a\nb"
        finished.state = .completed
        transcript.apply(.tool(finished))
        try require(transcript.sessionID == "s1", "The session ID is recorded")
        try require(transcript.messages.map(\.kind) == [.input, .assistant, .reasoning, .tool], "Messages and reasoning upsert by ID")
        try require(transcript.messages[2].text == "thinking", "Reasoning keeps its latest text")
        transcript.apply(.commandResult(command: "skills", text: "builtin:\n  - pr-stack"))
        try require(transcript.messages.last?.kind == .commandResult && transcript.messages.last?.title == "/skills",
                    "A command result keeps its command name")
        var replayed = AgentRuntimeTranscript()
        replayed.apply(.history([.userMessage(id: "u1", text: "Fix it"), .assistantText(id: "a1", text: "Done")]))
        try require(replayed.messages.map(\.text) == ["Fix it", "Done"], "Replayed history applies in one update, in order")
        var waiting = AgentRuntimeTranscript()
        waiting.expectTurn()
        try require(waiting.isAwaitingTurnStart && waiting.state == .running, "A sent message waits for its turn")
        waiting.apply(.commandResult(command: "skills", text: "none"))
        waiting.apply(.idle)
        try require(!waiting.isAwaitingTurnStart && waiting.state == .idle, "A command without a turn leaves the session idle")
        try require(transcript.messages[1].text == "Looking at the code", "Assistant text carries the full text so far")
        try require(transcript.messages[3].toolState == .completed && transcript.messages[3].text == "a\nb" && transcript.messages[3].detail == "ls"
                    && transcript.messages[3].title == "Bash", "A tool updates in place with its output and summary")
        try require(transcript.turn.state == .running && transcript.turn.status == .working, "A running turn reports working")
        transcript.apply(.approvalRequested(command))
        transcript.apply(.approvalRequested(command))
        try require(transcript.approvals == [command] && transcript.turn.status == .waitingForInput, "A pending approval waits for input once")
        transcript.apply(.approvalResolved(id: command.id))
        try require(transcript.approvals.isEmpty && transcript.turn.state == .running, "A resolved approval returns to running")
        transcript.apply(.options(AgentOptionsReport(model: .sonnet)))
        try require(transcript.options.model == .sonnet, "Reported options are kept")
        transcript.apply(.approvalRequested(question))
        transcript.apply(.turnEnded(id: "t1", outcome: .completed, error: nil))
        try require(transcript.approvals.isEmpty && transcript.turn.state == .idle && transcript.turn.outcome == .completed
                    && transcript.wait == .finished(.completed, error: nil), "Turn completion is explicit and withdraws approvals")
        transcript.apply(.turnStarted(id: "t2"))
        transcript.apply(.turnEnded(id: "t2", outcome: .failed, error: "Rate limited"))
        try require(transcript.turn.error == "Rate limited" && transcript.messages.last?.kind == .notice && transcript.messages.last?.text == "Rate limited",
                    "A failed turn shows its error as a notice")
        try require(transcript.messages.last?.presentation == .notice, "Notices have their own presentation")
        transcript.apply(.turnStarted(id: "t3"))
        transcript.apply(.turnEnded(id: "t3", outcome: .interrupted, error: nil))
        try require(transcript.wait == .finished(.interrupted, error: nil), "Interruption is a turn outcome")
        transcript.apply(.turnStarted(id: "t4"))
        transcript.apply(.exited(error: "crashed"))
        try require(transcript.hasExited && transcript.wait == .finished(.failed, error: "crashed") && transcript.turn.hasExited,
                    "A runtime that dies during a turn fails the turn")
        var expected = AgentRuntimeTranscript()
        expected.expectTurn()
        try require(expected.turn.state == .running, "A sent prompt counts as running until the turn starts")
        expected.apply(.turnStarted(id: nil))
        expected.apply(.turnEnded(id: nil, outcome: .completed, error: nil))
        try require(expected.turn.state == .idle && !expected.expectsTurn, "The expected turn is settled by its end")
        print("PASS runtime transcript reducer")
    }

    @MainActor static func nativeOptions() async throws {
        let runtime = FakeRuntime(provider: .claude, sessionID: "s-opt")
        let session = AgentRuntimeSession(agent: .claude, runtime: runtime, directory: "/tmp/worktree")
        try await session.start(resuming: "s-opt", model: "large", effort: "high")
        try require(runtime.calls.starts.first?.model == "large" && runtime.calls.starts.first?.effort == "high", "The saved model and effort reach the runtime")
        try require(session.resume?.model == "large" && session.resume?.effort == "high", "A resumed session keeps its model and effort")
        let reported = NativeAgentOptions(models: FakeRuntime.models, model: "small", effort: "low",
                                          commands: [NativeAgentCommand(name: "compact", summary: "Summarize", argument: "focus")])
        runtime.emit(.nativeOptions(reported))
        try await eventually("options reach the turn") { session.turn.options == reported }
        let chat = SessionChat(channel: RuntimeChannel(session: session))
        try require(chat[nativeModel: reported] == "small" && chat[nativeEffort: reported] == "low", "The reported model and effort show")
        chat[nativeModel: reported] = "large"
        try require(chat.shownNativeOptions(reported).model == "large" && chat.shownNativeOptions(reported).effort == nil,
                    "A new model shows at once and drops an effort it doesn't offer")
        try await eventually("model switch reaches the runtime") { runtime.calls.options.count == 1 }
        try require(runtime.calls.options.first?.0 == "large" && runtime.calls.options.first?.1 == nil, "Only the model is switched")
        try await eventually("the runtime confirms") { session.turn.options?.model == "large" }
        try require(session.resume?.model == "large", "The chosen model is saved for the next resume")
        chat[nativeEffort: reported] = "high"
        try await eventually("effort reaches the runtime") { runtime.calls.options.count == 2 }
        try require(runtime.calls.options.last?.0 == nil && runtime.calls.options.last?.1 == "high", "Only the effort changes")
        chat.forgetRequestedNativeOptions()
        chat[nativeModel: reported] = "broken"
        try await eventually("a refused switch is reverted") { chat.requestedNativeOptions == nil && chat.error != nil }
        try require(session.resume?.model == "large", "A refused model is not saved")
        do {
            try await session.setOptions(model: "unknown", effort: nil)
            throw Failure(description: "FAIL: an unlisted model was sent")
        } catch AgentRuntimeError.unknownModel(let model) {
            try require(model == "unknown", "The unlisted model is named")
        }
        let encoded = try JSONEncoder().encode(session.resume)
        let decoded = try JSONDecoder().decode(AgentResume.self, from: encoded)
        try require(decoded.model == "large" && decoded.effort == "high" && decoded.inTerminal.model == nil, "Model and effort persist only for native resumes")
        let commands = SessionChatSource.claude.nativeSlashCommands(reported: session.turn.options)
        try require(commands.contains { $0.name == "compact" } && commands.filter { $0.name == "compact" }.count == 1, "Reported commands merge without duplicates")
        try require(!commands.contains { $0.name == "model" || $0.name == "config" }, "TUI-only commands are not offered in native chats")
        try require(SessionChatSource.codex.nativeSlashCommands(reported: nil).isEmpty, "Codex offers only what its runtime reports")
        await session.stop()
        print("PASS runtime native options")
    }

    @MainActor static func nativeMode() async throws {
        let runtime = FakeRuntime(provider: .openCode, sessionID: "s-mode")
        let session = AgentRuntimeSession(agent: .openCode, runtime: runtime, directory: "/tmp/worktree")
        try await session.start(resuming: "s-mode", mode: "plan")
        try require(runtime.calls.starts.first?.mode == "plan", "The saved mode reaches the runtime")
        try require(session.mode == "plan" && session.resume?.mode == "plan", "A resumed session keeps its mode")
        let reported = NativeAgentOptions(models: FakeRuntime.models, model: "small", modes: FakeRuntime.modes, mode: "plan")
        runtime.emit(.nativeOptions(reported))
        try await eventually("options reach the turn") { session.turn.options == reported }
        let chat = SessionChat(channel: RuntimeChannel(session: session))
        try require(chat[nativeMode: reported] == "plan", "The reported mode shows")
        chat[nativeMode: reported] = "build"
        try require(chat.shownNativeOptions(reported).mode == "build" && chat.shownNativeOptions(reported).currentMode?.name == "Build", "A new mode shows at once")
        try await eventually("mode switch reaches the runtime") { runtime.calls.modes == ["build"] }
        try await eventually("the runtime confirms") { session.turn.options?.mode == "build" }
        try require(session.mode == "build" && session.resume?.mode == "build", "The chosen mode is saved for the next resume")
        chat.forgetRequestedNativeOptions()
        chat[nativeMode: reported] = "broken"
        try await eventually("a refused mode is reverted") { chat.requestedNativeOptions == nil && chat.error != nil }
        try require(session.resume?.mode == "build", "A refused mode is not saved")
        do {
            try await session.setMode("unknown")
            throw Failure(description: "FAIL: an unlisted mode was sent")
        } catch AgentRuntimeError.unknownMode(let mode) {
            try require(mode == "unknown" && runtime.calls.modes == ["build", "broken"], "The unlisted mode is named and never sent")
        }
        let plain = FakeRuntime(provider: .claude, sessionID: "s-plain")
        let bare = AgentRuntimeSession(agent: .claude, runtime: plain, directory: "/tmp/worktree")
        try await bare.start()
        try require(bare.resume?.mode == nil, "A session without a mode saves none")
        await session.stop()
        await bare.stop()
        print("PASS runtime native mode")
    }

    static func persistence() throws {
        let native = AgentResume(agent: .codex, sessionID: "thread-1", isNative: true)
        let encoded = try JSONEncoder().encode(native)
        let decodedResume = try JSONDecoder().decode(AgentResume.self, from: encoded)
        try require(decodedResume == native, "A native resume round-trips")
        let plain = try JSONEncoder().encode(AgentResume(agent: .claude, sessionID: "abc"))
        try require(!String(decoding: plain, as: UTF8.self).contains("isNative"), "A terminal resume is saved as before")
        let legacy = try JSONDecoder().decode(AgentResume.self, from: Data(#"{"agent":"claude","sessionID":"abc","skipsPermissions":true}"#.utf8))
        try require(!legacy.isNative && legacy.skipsPermissions, "A resume saved before native runtimes stays a terminal resume")
        try require(native.inTerminal.command == ["codex", "resume", "thread-1"] && !native.inTerminal.isNative,
                    "Continuing in Terminal uses the provider's resume command")
        let relaunched = AgentResume(agent: .claude, sessionID: "abc", isNative: true, directory: "/repo/sub")
        let decodedRelaunch = try JSONDecoder().decode(AgentResume.self, from: JSONEncoder().encode(relaunched))
        try require(decodedRelaunch.directory == "/repo/sub",
                    "A native resume keeps the folder its agent was relaunched from")
        try require(legacy.directory == nil && relaunched.inTerminal.directory == nil
                    && !String(decoding: plain, as: UTF8.self).contains("directory"),
                    "Older resumes decode without a folder, and terminal resumes save none")
        let moded = AgentResume(agent: .claude, sessionID: "abc", isNative: true, mode: "plan")
        let decodedMode = try JSONDecoder().decode(AgentResume.self, from: JSONEncoder().encode(moded))
        try require(decodedMode.mode == "plan" && moded.inTerminal.mode == nil, "A native resume keeps its mode and a terminal resume drops it")
        try require(legacy.mode == nil && !String(decoding: plain, as: UTF8.self).contains(#""mode""#), "Older resumes decode without a mode, and terminal resumes save none")
        var launch = AgentLaunch()
        try require(!launch.usesNativeRuntime(for: .codex), "Native runtimes are off by default")
        launch[nativeRuntime: .codex] = true
        let decoded = try JSONDecoder().decode(AgentLaunch.self, from: JSONEncoder().encode(launch))
        try require(decoded.usesNativeRuntime(for: .codex) && !decoded.usesNativeRuntime(for: .claude), "The native runtime setting is per provider")
        let old = try JSONDecoder().decode(AgentLaunch.self, from: Data(#"{"agent":"codex","onNewWorktree":true}"#.utf8))
        try require(old.nativeAgents.isEmpty && old.onNewWorktree, "Older launch settings decode with native runtimes off")
        print("PASS runtime persistence")
    }

    @MainActor static func sessionLifecycle() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        var changes = 0
        session.changed = { _ in changes += 1 }
        do {
            try await session.send("too early")
            throw Failure(description: "FAIL: sent before start")
        } catch AgentRuntimeError.notStarted {}
        try await session.start(prompt: "Hello")
        try require(runtime.calls.starts == [AgentRuntimeStart(directory: "/tmp/worktree")] && runtime.calls.sent == ["Hello"],
                    "Starting with a prompt starts the runtime in the worktree, then sends")
        try require(session.turn.state == .running, "The prompt is running until the runtime ends the turn")
        try await eventually("session ID arrives") { session.resume == AgentResume(agent: .codex, sessionID: "thread-1", isNative: true, directory: "/tmp/worktree") }
        let transcript = SessionTranscript()
        transcript.useRuntime(.codex, messages: session.transcript.messages, turn: session.turn, options: AgentOptions())
        try require(transcript.isNative && transcript.source == .codex && transcript.sent("x") == nil, "A runtime transcript never guesses sends from the screen")
        transcript.useJournal(ChatJournalRead(messages: [SessionMessage(kind: .assistant, text: "journal")]), from: .codex)
        try require(transcript.messages.isEmpty, "Journal reads never replace a runtime transcript")
        runtime.emit(.turnStarted(id: "t1"))
        runtime.emit(.userMessage(id: "u1", text: "Hello"))
        let chat = SessionChat(channel: RuntimeChannel(session: session))
        chat.reconcilePending(with: [])
        try await eventually("user message arrives") { session.transcript.messages.contains { $0.kind == .input && $0.text == "Hello" } }
        let pending = PendingChatMessage(text: "Next", prompt: "Next")
        let sent = await chat.send("Next", showing: pending)
        try require(sent && runtime.calls.sent.last == "Next", "Chat sends to the runtime")
        try require(chat.pendingMessages.count == 1, "A message sent to the runtime waits for its explicit confirmation")
        runtime.emit(.userMessage(id: "u2", text: "Next"))
        try await eventually("confirmation arrives") { session.transcript.messages.last?.text == "Next" }
        chat.reconcilePending(with: session.transcript.messages)
        try require(chat.pendingMessages.isEmpty, "The runtime's user message confirms the pending message")
        chat.interrupt()
        try await eventually("interrupt reaches the runtime") { runtime.calls.interrupts == 1 }
        runtime.emit(.turnEnded(id: "t1", outcome: .interrupted, error: nil))
        try await eventually("interruption ends the turn") { session.turn.state == .idle && session.turn.outcome == .interrupted }
        try require(changes > 0, "Each event notifies the owning terminal")
        await session.stop()
        try require(runtime.calls.stops == 1 && !session.isLive, "Stopping a session stops its runtime")
        do {
            try await session.send("after stop")
            throw Failure(description: "FAIL: sent after stop")
        } catch AgentRuntimeError.exited {}
        print("PASS runtime session lifecycle")
    }

    @MainActor static func singleResolution() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        try await session.start()
        runtime.emit(.turnStarted(id: "t1"))
        runtime.emit(.approvalRequested(command))
        try await eventually("approval arrives") { !session.turn.approvals.isEmpty }
        let mac = SessionChat(channel: RuntimeChannel(session: session))
        let phone = SessionChat(channel: RuntimeChannel(session: session))
        async let first = mac.respond(to: command, with: .decision(.allowOnce))
        async let second = phone.respond(to: command, with: .decision(.deny))
        let results = await [first, second]
        try require(results.filter { $0 }.count == 1, "Two devices answering at once resolve the request once")
        try require(runtime.calls.responses.count == 1 && runtime.calls.responses[0].0 == command.id, "Only one decision reaches the runtime")
        try require(session.turn.approvals.isEmpty, "The answered approval disappears at once")
        let loser = mac.error ?? phone.error
        try require(loser == AgentRuntimeError.unknownApproval.localizedDescription, "The late device is told the request was already answered")
        do {
            try await session.respond(to: command.id, with: .decision(.allowOnce))
            throw Failure(description: "FAIL: answered twice")
        } catch AgentRuntimeError.unknownApproval {}
        runtime.emit(.approvalRequested(question))
        try await eventually("question arrives") { session.turn.approval(question.id) != nil }
        do {
            try await session.respond(to: question.id, with: .answer("Green"))
            throw Failure(description: "FAIL: accepted an unoffered answer")
        } catch AgentRuntimeError.protocolError {}
        do {
            try await session.respond(to: question.id, with: .decision(.allowOnce))
            throw Failure(description: "FAIL: accepted an unoffered decision")
        } catch AgentRuntimeError.protocolError {}
        try require(session.turn.approval(question.id) != nil, "A rejected answer keeps the question pending")
        try await session.respond(to: question.id, with: .answer("Blue"))
        try require(runtime.calls.responses.last?.1 == .answer("Blue"), "A choice answers a question")
        runtime.emit(.approvalRequested(AgentApproval(id: "elsewhere", kind: .permission, title: "Read", decisions: [.allowOnce])))
        try await eventually("third approval arrives") { session.turn.approval("elsewhere") != nil }
        runtime.emit(.approvalResolved(id: "elsewhere"))
        try await eventually("resolved elsewhere") { session.turn.approval("elsewhere") == nil }
        do {
            try await session.respond(to: "elsewhere", with: .decision(.allowOnce))
            throw Failure(description: "FAIL: answered a request resolved elsewhere")
        } catch AgentRuntimeError.unknownApproval {}
        print("PASS approval single resolution")
    }

    @MainActor static func waitSemantics() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        try await session.start()
        try require(session.transcript.wait == .finished(nil, error: nil), "An idle session doesn't make wait block")
        try await session.send("Work")
        try require(session.transcript.wait == .running, "Wait blocks right after a send, before the runtime starts the turn")
        runtime.emit(.turnStarted(id: "t1"))
        runtime.emit(.tool(AgentRuntimeTool(id: "c", name: "Bash", summary: "sleep 30", state: .running)))
        try await eventually("turn starts") { session.transcript.turnsStarted == 1 }
        try require(session.transcript.wait == .running, "A silent running tool keeps wait blocking")
        runtime.emit(.approvalRequested(command))
        try await eventually("approval") { session.transcript.wait == .awaitingApproval(command) }
        try await session.respond(to: command.id, with: .decision(.allowForSession))
        try require(session.transcript.wait == .running, "Answering resumes the wait")
        runtime.emit(.turnEnded(id: "t1", outcome: .failed, error: "Tool crashed"))
        try await eventually("turn ends") { session.transcript.wait == .finished(.failed, error: "Tool crashed") }
        try await session.send("Again")
        runtime.emit(.turnStarted(id: "t2"))
        runtime.emit(.turnEnded(id: "t2", outcome: .completed, error: nil))
        try await eventually("second turn ends") { session.transcript.wait == .finished(.completed, error: nil) }
        let fast = FakeRuntime()
        let quick = AgentRuntimeSession(agent: .codex, runtime: fast, directory: "/tmp/worktree")
        try await quick.start()
        fast.emit(.turnStarted(id: "q"))
        fast.emit(.turnEnded(id: "q", outcome: .completed, error: nil))
        try await eventually("fast turn") { quick.transcript.turnsEnded == 1 }
        try require(quick.transcript.wait == .finished(.completed, error: nil), "A turn that ended before send returned doesn't block wait")
        print("PASS native wait semantics")
    }

    @MainActor static func twoSessionsInOneWorktree() async throws {
        let left = FakeRuntime(sessionID: "left")
        let right = FakeRuntime(sessionID: "right")
        let one = AgentRuntimeSession(agent: .codex, runtime: left, directory: "/tmp/shared")
        let two = AgentRuntimeSession(agent: .codex, runtime: right, directory: "/tmp/shared")
        try await one.start()
        try await two.start()
        left.emit(.turnStarted(id: "t"))
        left.emit(.approvalRequested(command))
        right.emit(.assistantText(id: "a", text: "Right only"))
        try await eventually("both sessions update") { !one.turn.approvals.isEmpty && !two.transcript.messages.isEmpty }
        try require(two.turn.approvals.isEmpty && two.turn.state == .idle && one.transcript.messages.isEmpty,
                    "Events stay in their own session even in the same worktree")
        try await one.respond(to: command.id, with: .decision(.allowOnce))
        try require(right.calls.responses.isEmpty && left.calls.responses.count == 1, "A decision reaches only its session")
        try require(one.resume?.sessionID == "left" && two.resume?.sessionID == "right", "Each session keeps its own provider session ID")
        print("PASS two native sessions in one worktree")
    }

    @MainActor static func startFailure() async throws {
        let runtime = FakeRuntime(startFailure: .executableNotFound("codex"))
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        do {
            try await session.start(prompt: "Hi")
            throw Failure(description: "FAIL: started without the executable")
        } catch AgentRuntimeError.executableNotFound {}
        try require(!session.isStarted && session.transcript.hasExited && session.turn.state == .idle && runtime.calls.sent.isEmpty,
                    "A failed start reports the error without sending the prompt")
        try require(session.transcript.messages.last?.kind == .notice, "The start error is shown in the conversation")
        let resumed = FakeRuntime()
        let restored = AgentRuntimeSession(agent: .codex, runtime: resumed, directory: "/tmp/worktree")
        try await restored.start(resuming: "thread-9")
        try require(resumed.calls.starts.first?.resume == "thread-9" && restored.sessionID == "thread-9", "A saved native session resumes through the runtime")
        print("PASS native start and resume")
    }

    static func idleEvent() throws {
        var expected = AgentRuntimeTranscript()
        expected.expectTurn()
        expected.apply(.idle)
        try require(expected.turn.state == .idle && !expected.expectsTurn && expected.wait == .finished(nil, error: nil),
                    "The runtime confirming no turn clears an expected turn")
        var running = AgentRuntimeTranscript()
        running.apply(.turnStarted(id: "t"))
        running.apply(.approvalRequested(command))
        running.apply(.idle)
        try require(running.turn.state == .idle && running.approvals.isEmpty && running.turnsEnded == 1,
                    "The runtime confirming no turn settles a running turn and its approvals")
        var exited = AgentRuntimeTranscript()
        exited.expectTurn()
        exited.apply(.exited(error: nil))
        try require(!exited.expectsTurn && exited.turn.state == .idle, "An exit clears an expected turn")
        print("PASS runtime idle event")
    }

    @MainActor static func bufferedInput() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        try await session.start()
        try await session.type("Fix ", submitting: false)
        try await session.type("the bug", submitting: false)
        try require(runtime.calls.sent.isEmpty && session.draft == "Fix the bug", "Text without enter stays a draft")
        try await session.type("", submitting: true)
        try require(runtime.calls.sent == ["Fix the bug"] && session.draft.isEmpty, "A bare enter sends the draft as one message")
        try await session.type("Next", submitting: false)
        try await session.press([.backspace, .space, .enter])
        try require(runtime.calls.sent.last == "Nex " && session.draft.isEmpty, "Keys edit the draft and enter sends it")
        try await session.type("", submitting: true)
        try await session.press([.enter])
        try require(runtime.calls.sent.count == 2, "Enter with an empty draft sends nothing")
        try await session.type("Draft", submitting: false)
        try await session.type(" and more", submitting: true)
        try require(runtime.calls.sent.last == "Draft and more", "Enter with text sends the draft followed by the text")
        try await session.press([.escape])
        try await session.press([.control(3)])
        try require(runtime.calls.interrupts == 2, "Escape and ctrl-c interrupt the turn")
        do {
            try await session.press([.up])
            throw Failure(description: "FAIL: an arrow key was accepted")
        } catch AgentRuntimeError.protocolError {}
        print("PASS native buffered input")
    }

    @MainActor static func idleWait() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        try await session.start()
        let start = Date.now
        try await session.send("Work")
        try require(!session.isSettled(quietFor: 0, since: start), "An idle wait doesn't return before the turn starts")
        runtime.emit(.turnStarted(id: "t"))
        try await eventually("turn starts") { session.transcript.turnsStarted == 1 }
        try require(!session.isSettled(quietFor: 0, since: start, now: start.addingTimeInterval(3_600)),
                    "An idle wait doesn't return while the turn runs, however quiet")
        runtime.emit(.turnEnded(id: "t", outcome: .completed, error: nil))
        try await eventually("turn ends") { session.transcript.turnsEnded == 1 }
        try require(session.isSettled(quietFor: 0, since: start), "Without idle seconds, the wait returns at the turn end")
        try require(!session.isSettled(quietFor: 5, since: start), "With idle seconds, the wait also needs quiet runtime events")
        try require(session.isSettled(quietFor: 5, since: start, now: session.lastEvent.addingTimeInterval(5)),
                    "The wait returns once the runtime has been quiet for the idle seconds")
        print("PASS native idle wait")
    }

    @MainActor static func stopDuringStart() async throws {
        let runtime = FakeRuntime(startDelay: .seconds(1))
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        let starting = Task { try await session.start(prompt: "Hi") }
        try await eventually("the runtime starts") { runtime.calls.starts.count == 1 }
        try require(runtime.calls.startsFinished == 0, "The session is stopped while its runtime is still starting")
        await session.stop()
        do {
            try await starting.value
            throw Failure(description: "FAIL: a stopped session finished starting")
        } catch AgentRuntimeError.exited {}
        try require(runtime.calls.stopsAfterStart == 1 && runtime.calls.sent.isEmpty && !session.isStarted && !session.isLive
                    && session.turn.state == .idle,
                    "A session stopped while starting stops its runtime once started and sends nothing")
        do {
            try await session.start()
            throw Failure(description: "FAIL: a stopped session started again")
        } catch AgentRuntimeError.exited {}
        try require(runtime.calls.starts.count == 1, "A stopped session never starts its runtime again")
        print("PASS native stop during start")
    }

    @MainActor static func lostAttachedTerminal() async throws {
        let attached = FakeRuntime(capabilities: [.liveAttach])
        let session = AgentRuntimeSession(agent: .openCode, runtime: attached, directory: "/tmp/worktree")
        try await session.start()
        try require(!session.hasLostAttachedTerminal, "A live attached session keeps its terminal")
        attached.emit(.exited(error: "Server crashed"))
        try await eventually("exit arrives") { session.transcript.hasExited }
        try require(session.hasLostAttachedTerminal && !session.isLive && session.transcript.exitError == "Server crashed",
                    "A crashed attached session gives its terminal back")
        await session.stop()
        try require(!session.hasLostAttachedTerminal, "An ended session no longer holds the terminal")
        let plain = FakeRuntime()
        let separate = AgentRuntimeSession(agent: .claude, runtime: plain, directory: "/tmp/worktree")
        try await separate.start()
        plain.emit(.exited(error: nil))
        try await eventually("plain exit arrives") { separate.transcript.hasExited }
        try require(!separate.hasLostAttachedTerminal && separate.resume != nil,
                    "A session without an attached terminal keeps Continue in Terminal after an exit")
        print("PASS native lost attached terminal")
    }

    @MainActor static func permissionsReachRuntime() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .codex, runtime: runtime, directory: "/tmp/worktree")
        try await session.start(skippingPermissions: true)
        try require(runtime.calls.starts.first?.skipsPermissions == true, "Skipping permissions reaches the runtime")
        try require(session.resume?.skipsPermissions == true && session.resume?.inTerminal.command?.count == 4,
                    "The saved resume keeps skipping permissions, in Terminal too")
        try require(session.conversationID == "codex:thread-1", "A native session names its conversation like the index")
        print("PASS native permissions")
    }

    static func panelReducer() throws {
        var transcript = AgentRuntimeTranscript()
        transcript.apply(.commandResult(command: "context", text: "12k / 200k tokens"))
        try require(transcript.panel == AgentPanel(id: "context", title: "/context", message: "12k / 200k tokens", isMonospaced: true)
                    && transcript.turn.panel == transcript.panel, "A command result opens a monospaced text panel in the turn")
        try require(transcript.messages.last?.kind == .commandResult, "A command result keeps its row in the transcript")
        transcript.closePanel("other")
        try require(transcript.panel != nil, "Closing another panel leaves the open one")
        transcript.closePanel("context")
        try require(transcript.panel == nil && transcript.turn.panel == nil, "Closing the panel clears it")
        transcript.show(FakeRuntime.skillsPanel(enabled: true))
        transcript.failPanel("skills", error: "Broken")
        try require(transcript.panel?.error == "Broken", "A failed action shows its error in the panel")
        transcript.apply(.exited(error: nil))
        try require(transcript.panel == nil, "An exit closes the panel")
        transcript.show(FakeRuntime.skillsPanel(enabled: true))
        try require(transcript.panel == nil, "An exited session opens no panel")
        let panel = FakeRuntime.skillsPanel(enabled: true)
        try require(panel.sections(matching: "PROJECT").first?.items.map(\.id) == ["pr-stack"], "The filter matches badges, ignoring case")
        try require(panel.sections(matching: "stack pull").first?.items.count == 1, "The filter matches subtitles")
        try require(panel.sections(matching: "zzz").isEmpty && panel.sections(matching: "  ").first?.items.count == 2,
                    "Sections without a match disappear and a blank filter keeps everything")
        let options = NativeAgentOptions(commands: [NativeAgentCommand(name: "skills", summary: "Skills", opensPanel: true),
                                                    NativeAgentCommand(name: "fleet", summary: "Fleet")])
        let commands = SessionChatSource.copilot.nativeSlashCommands(reported: options)
        try require(commands.first { $0.name == "skills" }?.opensPanel == true && commands.first { $0.name == "fleet" }?.opensPanel == false,
                    "Panel commands are marked in the slash menu")
        try require(commands.filter { $0.name == "skills" }.count == 1, "A built-in panel command is listed once")
        print("PASS native panel reducer")
    }

    @MainActor static func panelSession() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .copilot, runtime: runtime, directory: "/tmp/worktree")
        try await session.start()
        try await session.send("/skills")
        try require(runtime.calls.sent.isEmpty && session.panel?.id == "skills" && session.turn.panel?.id == "skills",
                    "A panel command opens its panel without sending a message")
        try require(session.turn.state == .idle && session.isSettled(quietFor: 0, since: .distantPast), "A panel starts no turn")
        try await session.send("/review now")
        try require(runtime.calls.sent == ["/review now"], "Other slash commands are sent to the agent")
        try await session.performPanel(AgentPanelRequest(panelID: "skills", itemID: "pr-stack", actionID: "toggle"))
        try require(session.panel?.sections.first?.items.first?.state == .off, "An action refreshes the panel")
        try await session.performPanel(AgentPanelRequest(panelID: "skills", itemID: "pr-stack", actionID: "fail"))
        try require(session.panel?.error == "Skill not found", "A failed action keeps the panel open with its error")
        try await session.performPanel(AgentPanelRequest(panelID: "skills", itemID: "pr-stack", actionID: "toggle"))
        try require(session.panel?.error == nil && session.panel?.sections.first?.items.first?.state == .on,
                    "The next action clears the error")
        do {
            try await session.performPanel(AgentPanelRequest(panelID: "mcp", actionID: "toggle"))
            throw Failure(description: "FAIL: an action ran on a closed panel")
        } catch AgentRuntimeError.protocolError {}
        try await session.performPanel(AgentPanelRequest(panelID: "skills", itemID: "pr-stack", actionID: "use"))
        try require(session.panel == nil && runtime.calls.sent.last == "Use the skill pr-stack" && session.turn.state == .running,
                    "A prompt outcome closes the panel and sends the text as a turn")
        runtime.emit(.idle)
        try await eventually("the turn settles") { session.turn.state == .idle }
        try await session.send("/skills")
        try await session.performPanel(AgentPanelRequest(panelID: "skills", actionID: "reload"))
        try require(session.panel == nil && session.transcript.messages.last?.kind == .notice
                    && session.transcript.messages.last?.text == "Skills reloaded", "A close outcome closes the panel and shows its notice")
        try await session.send("/skills")
        session.closePanel("skills")
        try require(session.panel == nil, "Closing the sheet closes the panel")
        await session.stop()
        print("PASS native panel session")
    }

    @MainActor static func panelChat() async throws {
        let runtime = FakeRuntime()
        let session = AgentRuntimeSession(agent: .copilot, runtime: runtime, directory: "/tmp/worktree")
        try await session.start()
        let chat = SessionChat(channel: RuntimeChannel(session: session))
        _ = await chat.send("/skills")
        guard let panel = chat.presented(session.turn.panel), let item = panel.sections.first?.items.first else {
            throw Failure(description: "FAIL: the panel isn't presented")
        }
        chat.trigger(primaryOf: item, in: panel.id)
        try require(chat.isPerformingPanel, "An action shows its progress")
        try await eventually("the toggle reaches the runtime") { !chat.isPerformingPanel }
        try require(runtime.calls.panelRequests.last == AgentPanelRequest(panelID: "skills", itemID: "pr-stack", actionID: "toggle"),
                    "A toggle runs the item's primary action")
        let remove = item.actions[2]
        chat.trigger(remove, item: item.id, in: panel.id)
        try require(chat.panelPrompt?.action == remove && runtime.calls.panelRequests.count == 1, "A destructive action asks to confirm first")
        chat.panelPrompt = nil
        try require(runtime.calls.panelRequests.count == 1, "A cancelled confirmation runs nothing")
        chat.trigger(item.actions[1], item: item.id, in: panel.id)
        chat.panelInput = "stack"
        chat.confirmPanelPrompt()
        try await eventually("the rename reaches the runtime") { runtime.calls.panelRequests.count == 2 }
        try require(runtime.calls.panelRequests.last?.input == "stack" && chat.panelPrompt == nil, "An input action sends the typed text")
        try await eventually("the rename closes the panel") { session.panel == nil && !chat.isPerformingPanel }
        try require(session.transcript.messages.last?.text == "Renamed to stack", "The outcome's notice reaches the transcript")
        _ = await chat.send("/skills")
        chat.closePanel("skills")
        try require(chat.presented(session.turn.panel) == nil, "Closing hides the panel at once")
        try await eventually("the close reaches the session") { session.panel == nil }
        chat.panelClosed()
        _ = await chat.send("/skills")
        try require(chat.presented(session.turn.panel)?.id == "skills", "The same panel opens again after a close")
        await session.stop()
        print("PASS native panel chat")
    }
}

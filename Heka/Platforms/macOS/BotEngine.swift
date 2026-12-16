import Foundation
import AppKit
import Observation

@MainActor @Observable final class BotEngine {
    struct Key: Hashable, Sendable {
        var bot: UUID
        var kind: BotConnectorKind
    }

    enum Status: Equatable, Sendable {
        case connecting
        case connected
        case retrying(String, Date)
        case rateLimited(String, Date)
        case failed(String)
    }

    struct NeedsYou: Identifiable, Equatable {
        var id: UUID
        var botID: UUID
        var botName: String
        var question: String
        var terminalID: UUID?
        var since: Date
    }

    struct Ignored: Identifiable, Equatable {
        var botID: UUID
        var kind: BotConnectorKind
        var senderID: String
        var senderName: String
        var date: Date

        var id: String { "\(botID)|\(kind.rawValue)|\(senderID.lowercased())" }
    }

    struct Clock {
        var now: @MainActor () -> Date = { .now }
        var sleep: @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
        var jitter: @Sendable () -> Double = { .random(in: 0...1) }
    }

    typealias Maker = @MainActor (Bot, BotConnectorKind, any BotSecretStore) async throws -> any BotConnector

    private struct Signature: Equatable {
        var settings: BotConnectorSettings
        var projectID: UUID
    }

    private struct Connection {
        var signature: Signature
        var task: Task<Void, Never>
    }

    private struct Chat {
        var key: Key
        var conversation: BotConversation
        var launch: AutomationLaunch?
        var approval: AgentApproval?
        var isWorking = true
    }

    static let refusalWindow: TimeInterval = 600
    static let chatLimit = 100
    static let ignoredLimit = 20

    let store: AutomationStore
    let secrets: any BotSecretStore
    private(set) var statuses: [Key: Status] = [:]
    private(set) var postProblems: [Key: String] = [:]
    private(set) var needsYou: [NeedsYou] = []
    private(set) var ignored: [Ignored] = []
    var failure: String?
    @ObservationIgnored var notify: @MainActor (_ title: String, _ body: String) -> Void = { _, _ in }
    @ObservationIgnored var announceWaiting: @MainActor (_ title: String, _ body: String, _ terminal: UUID?) -> Void = { _, _, _ in }
    @ObservationIgnored var knowledge: @MainActor (Bot) -> BotKnowledge = { _ in BotKnowledge() }
    @ObservationIgnored private let launcher: any AutomationLaunching
    @ObservationIgnored private let makeConnector: Maker
    @ObservationIgnored private let clock: Clock
    @ObservationIgnored private var connections: [Key: Connection] = [:]
    @ObservationIgnored private var connectors: [Key: any BotConnector] = [:]
    @ObservationIgnored private var chats: [String: Chat] = [:]
    @ObservationIgnored private var requests = BotRateLimiter()
    @ObservationIgnored private var refusals = BotRateLimiter(limit: 1, window: BotEngine.refusalWindow)
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isSuspended = false

    init(store: AutomationStore, launcher: any AutomationLaunching, secrets: any BotSecretStore, makeConnector: @escaping Maker, clock: Clock = Clock()) {
        self.store = store
        self.secrets = secrets
        self.launcher = launcher
        self.makeConnector = makeConnector
        self.clock = clock
    }

    var runningConnectionCount: Int { connections.count }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            (center, center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspend() }
            }),
            (center, center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resume() }
            }),
        ]
        rearm()
    }

    func stop() {
        isStarted = false
        generation &+= 1
        cancelAll()
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
    }

    func suspend() {
        isSuspended = true
        cancelAll()
    }

    func resume() {
        isSuspended = false
        rearm()
    }

    func reconnect(_ botID: UUID) {
        for key in connections.keys where key.bot == botID { cancel(key) }
        rearm()
    }

    func rearm() {
        guard isStarted else { return }
        generation &+= 1
        let current = generation
        let desired = withObservationTracking { self.desired() } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.rearm()
            }
        }
        for (key, connection) in connections where desired[key] != connection.signature { cancel(key) }
        guard !isSuspended else { return }
        for (key, signature) in desired where connections[key] == nil {
            statuses[key] = .connecting
            connections[key] = Connection(signature: signature, task: Task { [weak self] in await self?.loop(key) })
        }
        statuses = statuses.filter { desired[$0.key] != nil }
        postProblems = postProblems.filter { desired[$0.key] != nil }
    }

    func setEnabled(_ id: UUID, _ isEnabled: Bool) {
        do { try store.setBotEnabled(id, isEnabled) } catch { failure = error.localizedDescription }
    }

    func allow(_ entry: Ignored) {
        do { try store.allowSender(entry.senderID, on: entry.kind, in: entry.botID) } catch { failure = error.localizedDescription; return }
        ignored.removeAll { $0.id == entry.id }
    }

    func remove(_ id: UUID) {
        do { try store.removeBot(id) } catch { failure = error.localizedDescription; return }
        for key in connections.keys where key.bot == id { cancel(key) }
        needsYou.removeAll { $0.botID == id }
        ignored.removeAll { $0.botID == id }
        chats = chats.filter { $0.value.key.bot != id }
    }

    func test(_ kind: BotConnectorKind, of bot: Bot, typed: [String: String]) async -> Result<String, BotConnectorError> {
        do {
            let connector = try await makeConnector(bot, kind, TypedBotSecrets(stored: secrets, typed: typed))
            let result = try await connector.test()
            await connector.close()
            return .success(result)
        } catch let error as BotConnectorError {
            return .failure(error)
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    private func desired() -> [Key: Signature] {
        guard !store.isReadOnly else { return [:] }
        var result: [Key: Signature] = [:]
        for bot in store.bots where bot.isEnabled {
            for kind in bot.enabledConnectors {
                var settings = bot[kind]
                settings.allow = BotAllowList()
                result[Key(bot: bot.id, kind: kind)] = Signature(settings: settings, projectID: bot.projectID)
            }
        }
        return result
    }

    private func cancelAll() {
        for key in Array(connections.keys) { cancel(key) }
    }

    private func cancel(_ key: Key) {
        connections[key]?.task.cancel()
        connections[key] = nil
        if let connector = connectors.removeValue(forKey: key) { Task { await connector.close() } }
        statuses[key] = nil
    }

    private func loop(_ key: Key) async {
        guard let bot = store.bot(key.bot) else { return }
        let connector: any BotConnector
        do { connector = try await makeConnector(bot, key.kind, secrets) } catch {
            stopLoop(key, with: error)
            return
        }
        guard !Task.isCancelled else { await connector.close(); return }
        connectors[key] = connector
        var failures = 0
        while !Task.isCancelled {
            guard let current = store.bot(key.bot) else { return }
            let cursor = current.progress.cursors[key.kind.rawValue]
            do {
                let poll = try await connector.poll(cursor: cursor)
                guard !Task.isCancelled else { return }
                failures = 0
                statuses[key] = .connected
                if let next = poll.cursor, next != cursor {
                    store.updateProgress(ofBot: key.bot) { $0.cursors[key.kind.rawValue] = next }
                }
                for message in poll.messages { Task { await self.handle(message, key) } }
                if poll.wait > 0 { try await clock.sleep(poll.wait) }
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                let reason = error.localizedDescription
                switch error as? BotConnectorError {
                case .some(let known) where known.stopsRetrying:
                    stopLoop(key, with: error)
                    return
                case .rateLimited(let seconds):
                    statuses[key] = .rateLimited(reason, clock.now().addingTimeInterval(seconds))
                    try? await clock.sleep(seconds)
                default:
                    failures += 1
                    let delay = BotBackoff.delay(failures: failures, jitter: clock.jitter())
                    statuses[key] = .retrying(reason, clock.now().addingTimeInterval(delay))
                    try? await clock.sleep(delay)
                }
            }
        }
    }

    private func stopLoop(_ key: Key, with error: Error) {
        guard !Task.isCancelled else { return }
        let reason = error.localizedDescription
        statuses[key] = .failed(reason)
        if let connector = connectors.removeValue(forKey: key) { Task { await connector.close() } }
        let name = store.bot(key.bot)?.name ?? ""
        notify(String(localized: "The bot “\(name)” stopped listening on \(key.kind.title)"), reason)
    }

    private func handle(_ message: BotIncoming, _ key: Key) async {
        guard let bot = store.bot(key.bot), connectors[key] != nil else { return }
        let now = clock.now()
        guard !bot.progress.seen.contains(message.id) else { return }
        store.updateProgress(ofBot: bot.id) {
            $0.seen.append(message.id)
            if $0.seen.count > BotProgress.seenLimit { $0.seen.removeFirst($0.seen.count - BotProgress.seenLimit) }
        }
        let sender = "\(bot.id)|\(key.kind.rawValue)|\(message.senderID.lowercased())"
        if case .refused(let reason) = bot[key.kind].allow.decide(message) {
            let entry = Ignored(botID: bot.id, kind: key.kind, senderID: message.senderID, senderName: message.senderName, date: now)
            ignored.removeAll { $0.id == entry.id }
            ignored.insert(entry, at: 0)
            if ignored.count > Self.ignoredLimit { ignored.removeLast() }
            guard refusals.allow(sender, at: now) else { return }
            if message.isDirect { await post(reason, to: message.conversation, key) }
            return
        }
        guard bot.isRecent(message, now: now) else {
            let reason = String(localized: "Missed while Heka was offline: this arrived \(message.date.formatted(date: .abbreviated, time: .shortened)), longer ago than this bot’s limit of \(bot.maximumAgeMinutes) minutes. Send it again if you still want it.")
            recordSkipped(bot, String(localized: "Missed while offline: \(key.kind.title) request from \(message.senderName)"), reason, now)
            await post(reason, to: message.conversation, key)
            return
        }
        let chatKey = Self.chatKey(bot.id, message.conversation)
        let isAnswer = chats[chatKey]?.approval != nil
        guard isAnswer || requests.allow(sender, at: now) else {
            await post(String(localized: "Too many requests in a short time. Wait a few minutes, then try again."), to: message.conversation, key)
            return
        }
        if chats[chatKey] != nil {
            await continueChat(chatKey, message, bot)
        } else {
            await startRun(chatKey, message, bot, key)
        }
    }

    private static func chatKey(_ bot: UUID, _ conversation: BotConversation) -> String {
        "\(bot.uuidString)|\(conversation.key)"
    }

    private func recordSkipped(_ bot: Bot, _ cause: String, _ reason: String, _ now: Date) {
        store.record(AutomationRun(automationID: bot.id, startedAt: now, endedAt: now, outcome: .skipped, cause: cause, error: reason))
    }

    private func startRun(_ chatKey: String, _ message: BotIncoming, _ bot: Bot, _ key: Key) async {
        let now = clock.now()
        let cause = String(localized: "\(key.kind.title) · \(message.senderName): \(String(message.text.prefix(80)))")
        if store.activeRunCount >= AutomationEngine.concurrentRunLimit {
            let reason = String(localized: "Heka is busy: \(AutomationEngine.concurrentRunLimit) runs are already going, which is the limit. Try again when one has finished.")
            recordSkipped(bot, cause, reason, now)
            await post(reason, to: message.conversation, key)
            return
        }
        if let blocker = launcher.blocker(for: bot.automation) {
            recordSkipped(bot, cause, blocker.reason, now)
            await post(String(localized: "Heka can’t run this bot right now. Its owner can see why in Heka, under Window → Automations."), to: message.conversation, key)
            return
        }
        var run = AutomationRun(automationID: bot.id, startedAt: now, cause: cause)
        let branch = bot.branch(for: run.id)
        store.record(run)
        if chats.count >= Self.chatLimit { chats = chats.filter { $0.value.isWorking || $0.value.approval != nil } }
        chats[chatKey] = Chat(key: key, conversation: message.conversation)
        let ack = branch.map { String(localized: "On it. I’m working on the branch \($0).") } ?? String(localized: "On it.")
        Task { await post(ack, to: message.conversation, key) }
        do {
            let launch = try await launcher.launch(bot.automation, prompt: BotPrompt.assemble(bot: bot, knowledge: knowledge(bot), message: message),
                                                   branch: branch)
            run.apply(launch)
            store.record(run)
            chats[chatKey]?.launch = launch
        } catch {
            run.apply((error as? AutomationLaunchError)?.launch)
            chats[chatKey] = nil
            finish(run, failure: error.localizedDescription, bot: bot)
            await post(String(localized: "I couldn’t start this request. Its owner can see why in Heka, under Window → Automations."), to: message.conversation, key)
            return
        }
        await monitor(chatKey, run, bot)
    }

    private func continueChat(_ chatKey: String, _ message: BotIncoming, _ bot: Bot) async {
        guard var chat = chats[chatKey] else { return }
        let key = chat.key
        if let approval = chat.approval, let launch = chat.launch {
            switch BotAnswer.map(message.text, to: approval, allowsApprovals: bot.allowsApprovalsFromChat) {
            case .refuse(let text):
                await post(text, to: message.conversation, key)
            case .send(let response):
                do {
                    try await launcher.answer(response, approvalID: approval.id, to: launch)
                    await post(String(localized: "Sent. I’m continuing."), to: message.conversation, key)
                } catch {
                    recordFailure(String(localized: "Couldn’t send the answer to the agent: \(error.localizedDescription)"), for: bot)
                    await post(String(localized: "I couldn’t pass that answer on. Its owner can see why in Heka."), to: message.conversation, key)
                }
            }
            return
        }
        guard let launch = chat.launch else {
            await post(String(localized: "I’m still starting. Send your message again in a minute."), to: message.conversation, key)
            return
        }
        guard !chat.isWorking else {
            await post(String(localized: "I’m still working on the previous message. Send this again when I’ve answered."), to: message.conversation, key)
            return
        }
        guard launcher.isConversational(launch) else {
            chats[chatKey] = nil
            await startRun(chatKey, message, bot, key)
            return
        }
        if store.activeRunCount >= AutomationEngine.concurrentRunLimit {
            await post(String(localized: "Heka is busy: \(AutomationEngine.concurrentRunLimit) runs are already going, which is the limit. Try again when one has finished."),
                       to: message.conversation, key)
            return
        }
        var run = AutomationRun(automationID: bot.id, startedAt: clock.now(), cause: String(localized: "Follow-up · \(message.senderName): \(String(message.text.prefix(80)))"))
        run.apply(launch)
        store.record(run)
        chat.isWorking = true
        chats[chatKey] = chat
        do {
            try await launcher.send(BotPrompt.followUp(message: message), to: launch)
        } catch {
            chats[chatKey] = nil
            finish(run, failure: error.localizedDescription, bot: bot)
            await post(String(localized: "I couldn’t pass your message on. Send it again to start a new session."), to: message.conversation, key)
            return
        }
        await monitor(chatKey, run, bot)
    }

    private func monitor(_ chatKey: String, _ run: AutomationRun, _ bot: Bot) async {
        guard let launch = chats[chatKey]?.launch, let key = chats[chatKey]?.key, let conversation = chats[chatKey]?.conversation else { return }
        var ignoring: String?
        while true {
            let turn = await launcher.settledTurn(of: launch, ignoring: ignoring)
            switch turn {
            case .awaiting(let approval):
                ignoring = approval.id
                chats[chatKey]?.approval = approval
                let question = BotAnswer.question(for: approval, allowsApprovals: bot.allowsApprovalsFromChat)
                needsYou.removeAll { $0.id == run.id }
                needsYou.append(NeedsYou(id: run.id, botID: bot.id, botName: bot.name, question: question, terminalID: launch.terminalID, since: clock.now()))
                store.markWaiting(run.id, of: bot.id, since: clock.now())
                announceWaiting(String(localized: "“\(bot.name)” is waiting for your approval"),
                                AgentNotificationContent.clipped(approval.title) ?? String(localized: "Open its terminal to approve or answer. The run stays paused until you do."),
                                launch.terminalID)
                await post(question, to: conversation, key)
            case .resumed:
                ignoring = nil
                store.markWaiting(run.id, of: bot.id, since: nil)
                chats[chatKey]?.approval = nil
                needsYou.removeAll { $0.id == run.id }
            case .finished(let reply, let pullRequest, let failure):
                chats[chatKey]?.approval = nil
                chats[chatKey]?.isWorking = false
                needsYou.removeAll { $0.id == run.id }
                finish(run, failure: failure, bot: bot)
                let footer = pullRequest.map { String(localized: "Pull request: \($0)") }
                let text = failure == nil ? reply ?? String(localized: "Done. I have nothing to add.") : String(localized: "I couldn’t finish this request. Its owner can see why in Heka, under Window → Automations.")
                await post(text, to: conversation, key, footer: footer)
                if !launcher.isConversational(launch) { chats[chatKey] = nil }
                return
            case .ended(let failure):
                needsYou.removeAll { $0.id == run.id }
                chats[chatKey] = nil
                finish(run, failure: failure, bot: bot)
                await post(failure == nil ? String(localized: "The agent finished. It runs in a terminal, so Heka can’t read its answer: its owner can open the terminal in Heka to see the result.")
                                          : String(localized: "The session ended with an error. Its owner can see why in Heka, under Window → Automations."),
                           to: conversation, key)
                return
            }
        }
    }

    private func recordFailure(_ message: String, for bot: Bot) {
        notify(String(localized: "The bot “\(bot.name)” failed"), message)
    }

    private func finish(_ run: AutomationRun, failure: String?, bot: Bot) {
        var run = run
        run.endedAt = clock.now()
        run.outcome = failure == nil ? .finished : .failed
        run.error = failure
        store.record(run)
        if let failure { notify(String(localized: "The bot “\(bot.name)” failed"), failure) }
    }

    private func post(_ text: String, to conversation: BotConversation, _ key: Key, footer: String? = nil) async {
        guard let connector = connectors[key] else {
            postProblems[key] = String(localized: "Couldn’t post a reply on \(key.kind.title): the connection is closed. Heka doesn’t retry: send the request again.")
            return
        }
        do {
            try await connector.send(BotFormat.text(text, for: key.kind, footer: footer), to: conversation)
            postProblems[key] = nil
        } catch {
            postProblems[key] = String(localized: "Couldn’t post a reply on \(key.kind.title): \(error.localizedDescription)")
        }
    }
}

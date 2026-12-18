import Foundation

enum CoordinationParty: Equatable, Sendable {
    case user
    case terminal(UUID)

    var terminalID: UUID? {
        if case .terminal(let id) = self { id } else { nil }
    }

    init(_ terminalID: UUID?) {
        self = terminalID.map(Self.terminal) ?? .user
    }
}

struct CoordinationMessage: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case info, question, done, blocked, reply

        static let sendable: [Kind] = [.info, .question, .done, .blocked]

    }

    var id = UUID()
    var thread: UUID
    var from: UUID?
    var to: UUID?
    var kind: Kind
    var text: String
    var replyTo: UUID? = nil
    var sentAt = Date.now.formatted(CoordinationMessage.timestampStyle)
    var isRead = false
    var isAnswered: Bool? = nil

    static let timestampStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    var awaitsReply: Bool { kind == .question && isAnswered != true }
    var mailbox: UUID? { to ?? from }
}

struct CoordinationTask: Codable, Identifiable, Equatable, Sendable {
    enum Status: String, Codable, CaseIterable, Sendable {
        case pending, running, blocked, done, failed

        var isFinished: Bool { self == .done || self == .failed }
    }

    var id = UUID()
    var board: UUID
    var title: String
    var status = Status.pending
    var dependsOn: [UUID] = []
    var assignee: UUID? = nil
    var isGate = false
    var note: String? = nil
    var ready: Bool? = nil
}

struct CoordinationState: Codable, Equatable, Sendable {
    static let maximumTextBytes = 16_384
    static let mailboxMessageLimit = 200
    static let mailboxByteLimit = 262_144
    static let boardTaskLimit = 200
    static let maximumTitleLength = 200
    static let maximumNoteBytes = 2_048
    static let maximumDependencies = 32

    var version = 1
    var parents: [UUID: UUID] = [:]
    var mailboxes: [UUID: [CoordinationMessage]] = [:]
    var boards: [UUID: [CoordinationTask]] = [:]

    var isEmpty: Bool { parents.isEmpty && mailboxes.isEmpty && boards.isEmpty }

    func descendants(of terminal: UUID) -> Set<UUID> {
        let childrenOf = Dictionary(grouping: parents.keys) { parents[$0]! }
        var found: Set<UUID> = []
        var frontier = [terminal]
        while let next = frontier.popLast() {
            for child in childrenOf[next] ?? [] where found.insert(child).inserted { frontier.append(child) }
        }
        return found
    }

    func hasActivity(for terminal: UUID) -> Bool {
        parents[terminal] != nil || mailboxes[terminal] != nil || boards[terminal] != nil || parents.values.contains(terminal)
    }

    func lineage(of terminal: UUID) -> [UUID] {
        var chain = [terminal]
        while let parent = parents[chain[chain.count - 1]], !chain.contains(parent) { chain.append(parent) }
        return chain
    }

    @discardableResult
    mutating func send(from: UUID?, to: UUID?, kind: CoordinationMessage.Kind, text: String,
                       thread: UUID? = nil, replyTo: UUID? = nil) throws -> CoordinationMessage {
        guard let mailbox = to ?? from else { throw WorkspaceError(message: String(localized: "A message needs a sender or a recipient terminal.")) }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw WorkspaceError(message: String(localized: "The message is empty: add the text after -- or with --stdin."))
        }
        guard text.utf8.count <= Self.maximumTextBytes else { throw Self.oversizedText }
        var message = CoordinationMessage(thread: thread ?? UUID(), from: from, to: to, kind: kind, text: text, replyTo: replyTo)
        if thread == nil { message.thread = message.id }
        message.isRead = to == nil && kind != .question
        var messages = mailboxes[mailbox, default: []]
        messages.append(message)
        var bytes = messages.reduce(0) { $0 + $1.text.utf8.count }
        while messages.count > Self.mailboxMessageLimit || bytes > Self.mailboxByteLimit {
            guard let evicted = messages.dropLast().firstIndex(where: { $0.isRead && !$0.awaitsReply }) else {
                throw WorkspaceError(message: to == nil
                    ? String(localized: "The user already has \(messages.count - 1) unanswered questions from this terminal. Wait for an answer before asking again.")
                    : String(localized: "The recipient’s inbox is full of unread messages (\(messages.count - 1)). Wait until it reads them with heka message inbox, then send again."))
            }
            bytes -= messages[evicted].text.utf8.count
            messages.remove(at: evicted)
        }
        mailboxes[mailbox] = messages
        return message
    }

    static var oversizedText: WorkspaceError {
        WorkspaceError(message: String(localized: "The message is too long: \(maximumTextBytes / 1_024) KB at most. Write the details to a file in the worktree and send its path."))
    }

    @discardableResult
    mutating func reply(to messageID: UUID, from: UUID?, text: String) throws -> CoordinationMessage {
        guard let (mailbox, index) = location(of: messageID, addressedTo: from) else {
            throw WorkspaceError(message: String(localized: "Message not found in this terminal’s inbox. Get its id with heka message inbox."))
        }
        let original = mailboxes[mailbox]![index]
        guard !(original.kind == .question && original.isAnswered == true) else {
            throw WorkspaceError(message: String(localized: "This question was already answered."))
        }
        guard original.from != nil || from != nil else {
            throw WorkspaceError(message: String(localized: "This message has no terminal to reply to."))
        }
        mailboxes[mailbox]![index].isAnswered = original.kind == .question ? true : original.isAnswered
        mailboxes[mailbox]![index].isRead = true
        do {
            return try send(from: from, to: original.from, kind: .reply, text: text, thread: original.thread, replyTo: original.id)
        } catch {
            mailboxes[mailbox]?[index] = original
            throw error
        }
    }

    private func location(of messageID: UUID, addressedTo recipient: UUID?) -> (mailbox: UUID, index: Int)? {
        if let recipient {
            return mailboxes[recipient]?.firstIndex { $0.id == messageID && $0.to == recipient }.map { (recipient, $0) }
        }
        for (mailbox, messages) in mailboxes {
            if let index = messages.firstIndex(where: { $0.id == messageID && $0.to == nil }) { return (mailbox, index) }
        }
        return nil
    }

    func inbox(of terminal: UUID, unread: Bool = false, thread: UUID? = nil) -> [CoordinationMessage] {
        (mailboxes[terminal] ?? []).filter { $0.to == terminal && (!unread || !$0.isRead) && (thread == nil || $0.thread == thread) }
    }

    func nextUnread(for terminal: UUID, from sender: CoordinationParty? = nil, kinds: Set<CoordinationMessage.Kind> = []) -> CoordinationMessage? {
        mailboxes[terminal]?.first { message in
            message.to == terminal && !message.isRead && (sender == nil || CoordinationParty(message.from) == sender)
                && (kinds.isEmpty || kinds.contains(message.kind))
        }
    }

    func answer(to question: UUID, for terminal: UUID) -> CoordinationMessage? {
        mailboxes[terminal]?.first { $0.to == terminal && $0.replyTo == question }
    }

    mutating func markRead(_ ids: Set<UUID>, in terminal: UUID) {
        guard var messages = mailboxes[terminal] else { return }
        for index in messages.indices where ids.contains(messages[index].id) && messages[index].to == terminal { messages[index].isRead = true }
        mailboxes[terminal] = messages
    }

    func messages(involving terminals: Set<UUID>) -> [CoordinationMessage] {
        mailboxes.values.joined()
            .filter { message in message.from.map(terminals.contains) == true || message.to.map(terminals.contains) == true }
            .sorted { $0.sentAt < $1.sentAt }
    }

    func tasks(visibleTo terminal: UUID) -> [CoordinationTask] {
        lineage(of: terminal).flatMap { describedTasks(of: $0) }
    }

    func describedTasks(of board: UUID) -> [CoordinationTask] {
        guard let tasks = boards[board] else { return [] }
        let done = Set(tasks.lazy.filter { $0.status == .done }.map(\.id))
        return tasks.map { task in
            var task = task
            task.ready = task.status == .pending && task.dependsOn.allSatisfy(done.contains)
            return task
        }
    }

    func task(_ id: UUID, visibleTo terminal: UUID?) -> CoordinationTask? {
        location(ofTask: id, visibleTo: terminal).map { boards[$0.board]![$0.index] }
    }

    private func location(ofTask id: UUID, visibleTo terminal: UUID?) -> (board: UUID, index: Int)? {
        for board in terminal.map(lineage(of:)) ?? Array(boards.keys) {
            if let index = boards[board]?.firstIndex(where: { $0.id == id }) { return (board, index) }
        }
        return nil
    }

    private static var unknownTask: WorkspaceError {
        WorkspaceError(message: String(localized: "Task not found on this terminal’s board or its parents’. Get its id with heka task list."))
    }

    @discardableResult
    mutating func createTask(board: UUID, title: String, dependsOn: [UUID] = [], assignee: UUID? = nil, isGate: Bool = false) throws -> CoordinationTask {
        let title = try Self.validated(title: title)
        var tasks = boards[board] ?? []
        var dependencies: [UUID] = []
        for id in dependsOn where !dependencies.contains(id) {
            guard tasks.contains(where: { $0.id == id }) else {
                throw WorkspaceError(message: String(localized: "Unknown task: \(id.uuidString). A dependency must be a task of this terminal’s own board (see heka task list)."))
            }
            dependencies.append(id)
        }
        guard dependencies.count <= Self.maximumDependencies else {
            throw WorkspaceError(message: String(localized: "Too many dependencies: \(Self.maximumDependencies) at most."))
        }
        if isGate, assignee != nil {
            throw WorkspaceError(message: String(localized: "A decision gate can’t be assigned: only the user completes it, in Heka."))
        }
        while tasks.count >= Self.boardTaskLimit {
            let needed = Set(tasks.flatMap(\.dependsOn)).union(dependencies)
            guard let evicted = tasks.firstIndex(where: { $0.status.isFinished && !needed.contains($0.id) }) else {
                throw WorkspaceError(message: String(localized: "This board is full: \(Self.boardTaskLimit) tasks at most, and none is finished and free of dependents. Finish tasks before adding more."))
            }
            tasks.remove(at: evicted)
        }
        let task = CoordinationTask(board: board, title: title, dependsOn: dependencies, assignee: assignee, isGate: isGate)
        tasks.append(task)
        boards[board] = tasks
        return describedTasks(of: board).last ?? task
    }

    @discardableResult
    mutating func updateTask(_ id: UUID, by terminal: UUID, status: CoordinationTask.Status? = nil, note: String? = nil,
                             assignee: UUID? = nil) throws -> CoordinationTask {
        guard let (board, index) = location(ofTask: id, visibleTo: terminal) else { throw Self.unknownTask }
        var task = boards[board]![index]
        guard !task.isGate else {
            throw WorkspaceError(message: String(localized: "“\(task.title)” is a decision gate: only the user can approve or reject it, in Heka (Coordination, from the terminal’s menu). Wait for it with heka task wait."))
        }
        guard terminal == board || terminal == task.assignee else {
            throw WorkspaceError(message: String(localized: "Only the terminal that created “\(task.title)” or the one it is assigned to can update it."))
        }
        if let status {
            if [.running, .done].contains(status) { try requireDependenciesDone(of: task, on: board) }
            task.status = status
        }
        if let note { task.note = try Self.validated(note: note) }
        if let assignee { task.assignee = assignee }
        boards[board]![index] = task
        return describedTasks(of: board)[index]
    }

    @discardableResult
    mutating func decideGate(_ id: UUID, approved: Bool, note: String = "") throws -> CoordinationTask {
        guard let (board, index) = location(ofTask: id, visibleTo: nil), boards[board]![index].isGate else {
            throw WorkspaceError(message: String(localized: "This decision gate no longer exists: its board was removed with its terminal."))
        }
        var task = boards[board]![index]
        guard !task.status.isFinished else {
            throw WorkspaceError(message: String(localized: "This gate was already decided."))
        }
        if approved { try requireDependenciesDone(of: task, on: board) }
        task.status = approved ? .done : .failed
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { task.note = try Self.validated(note: note) }
        boards[board]![index] = task
        return task
    }

    func failedDependency(of task: CoordinationTask) -> (task: CoordinationTask, dependency: CoordinationTask)? {
        let tasks = boards[task.board] ?? []
        var visited: Set<UUID> = [task.id]
        var queue = [task]
        while let current = queue.popLast() {
            for id in current.dependsOn where visited.insert(id).inserted {
                guard let dependency = tasks.first(where: { $0.id == id }) else { continue }
                if dependency.status == .failed { return (current, dependency) }
                if dependency.status != .done { queue.append(dependency) }
            }
        }
        return nil
    }

    private func requireDependenciesDone(of task: CoordinationTask, on board: UUID) throws {
        let waiting = (boards[board] ?? []).filter { task.dependsOn.contains($0.id) && $0.status != .done }
        guard waiting.isEmpty else {
            let titles = waiting.map { "“\($0.title)” (\($0.status.rawValue))" }.joined(separator: ", ")
            throw WorkspaceError(message: String(localized: "“\(task.title)” isn’t ready: it depends on \(titles). Wait with heka task wait."))
        }
    }

    private static func validated(title: String) throws -> String {
        let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !title.isEmpty else { throw WorkspaceError(message: String(localized: "A task title is required: --title TEXT.")) }
        guard title.count <= maximumTitleLength else {
            throw WorkspaceError(message: String(localized: "The task title is too long: \(maximumTitleLength) characters at most."))
        }
        return title
    }

    private static func validated(note: String) throws -> String {
        guard note.utf8.count <= maximumNoteBytes else {
            throw WorkspaceError(message: String(localized: "The note is too long: \(maximumNoteBytes / 1_024) KB at most."))
        }
        return note
    }

    func newlyReady(after finished: Set<UUID>) -> [CoordinationTask] {
        let touched = Set(boards.filter { $0.value.contains { finished.contains($0.id) } }.keys)
        return touched.flatMap { describedTasks(of: $0) }.filter { $0.ready == true && !finished.isDisjoint(with: $0.dependsOn) }
    }

    func tree(of board: UUID, name: (UUID) -> String) -> String {
        let tasks = describedTasks(of: board)
        var dependents: [UUID: [CoordinationTask]] = [:]
        for task in tasks { for dependency in task.dependsOn { dependents[dependency, default: []].append(task) } }
        var lines: [String] = []
        var shown: Set<UUID> = []
        var pending = tasks.filter(\.dependsOn.isEmpty).reversed().map { (task: $0, depth: 0) }
        while let (task, depth) = pending.popLast() {
            let repeated = !shown.insert(task.id).inserted
            var line = String(repeating: "  ", count: depth) + "[\(task.ready == true ? "ready" : task.status.rawValue)] " + task.title
            if task.isGate { line += " (gate)" }
            if let assignee = task.assignee { line += " → " + name(assignee) }
            line += " " + task.id.uuidString
            lines.append(repeated ? line + " (see above)" : line)
            if !repeated { pending += (dependents[task.id] ?? []).reversed().map { ($0, depth + 1) } }
        }
        return lines.joined(separator: "\n")
    }

    var knownTerminals: Set<UUID> {
        Set(parents.keys).union(parents.values).union(mailboxes.keys).union(boards.keys)
            .union(boards.values.joined().compactMap(\.assignee))
    }

    @discardableResult
    mutating func removeTerminals(notIn existing: Set<UUID>) -> Set<UUID> {
        let removed = knownTerminals.subtracting(existing)
        guard !removed.isEmpty else { return [] }
        parents = parents.filter { !removed.contains($0.key) && !removed.contains($0.value) }
        for id in removed {
            mailboxes[id] = nil
            boards[id] = nil
        }
        let closedNote = String(localized: "Its assignee’s terminal was closed before the task was finished.")
        for board in Array(boards.keys) {
            boards[board] = boards[board]!.map { task in
                guard let assignee = task.assignee, removed.contains(assignee) else { return task }
                var task = task
                task.assignee = nil
                if task.status == .running || task.status == .blocked {
                    task.status = .failed
                    task.note = closedNote
                }
                return task
            }
        }
        return removed
    }

    var attention: [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for (terminal, messages) in mailboxes {
            let questions = messages.count { $0.to == nil && $0.awaitsReply }
            if questions > 0 { counts[terminal] = questions }
        }
        for board in boards.keys {
            let gates = describedTasks(of: board).count { $0.isGate && $0.ready == true }
            if gates > 0 { counts[board, default: 0] += gates }
        }
        return counts
    }

    func sanitized() -> CoordinationState {
        var state = self
        state.mailboxes = mailboxes.mapValues { Array($0.suffix(Self.mailboxMessageLimit)) }.filter { !$0.value.isEmpty }
        state.boards = boards.mapValues { tasks in
            var earlier: Set<UUID> = []
            return tasks.prefix(Self.boardTaskLimit).map { task in
                var task = task
                task.dependsOn = task.dependsOn.filter(earlier.contains)
                task.ready = nil
                earlier.insert(task.id)
                return task
            }
        }.filter { !$0.value.isEmpty }
        for (board, tasks) in state.boards { state.boards[board] = tasks.map { var task = $0; task.board = board; return task } }
        state.parents = parents.filter { $0.key != $0.value }
        return state
    }
}

extension CoordinationState {
    enum CodingKeys: String, CodingKey { case version, parents, mailboxes, boards }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        parents = try container.decodeIfPresent([String: UUID].self, forKey: .parents)?.keyedByUUID ?? [:]
        mailboxes = try container.decodeIfPresent([String: [CoordinationMessage]].self, forKey: .mailboxes)?.keyedByUUID ?? [:]
        boards = try container.decodeIfPresent([String: [CoordinationTask]].self, forKey: .boards)?.keyedByUUID ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(parents.keyedByUUIDString, forKey: .parents)
        try container.encode(mailboxes.keyedByUUIDString, forKey: .mailboxes)
        try container.encode(boards.keyedByUUIDString, forKey: .boards)
    }
}

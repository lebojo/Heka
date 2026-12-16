import Foundation

enum CoordinationWait {
    static let askTimeout: Double = 600
}

struct CoordinationRequest: Codable, Sendable {
    var peer: String?
    var thread: UUID?
    var kind: CoordinationMessage.Kind?
    var messageID: UUID?
    var unread: Bool?
    var nudge: Bool?
    var taskIDs: [UUID]?
    var all: Bool?
    var returnsOnFirst: Bool?
    var tree: Bool?
    var title: String?
    var dependsOn: [UUID]?
    var assignee: UUID?
    var gate: Bool?
    var status: CoordinationTask.Status?
    var note: String?
}

struct CoordinationMessageReport: Codable, Equatable, Sendable {
    var id: UUID
    var thread: UUID
    var from: String
    var to: String
    var kind: String
    var text: String
    var replyTo: UUID?
    var sentAt: String
    var read: Bool
    var answered: Bool?

    static let user = "user"

    init(_ message: CoordinationMessage) {
        id = message.id
        thread = message.thread
        from = message.from?.uuidString ?? Self.user
        to = message.to?.uuidString ?? Self.user
        kind = message.kind.rawValue
        text = message.text
        replyTo = message.replyTo
        sentAt = message.sentAt
        read = message.isRead
        answered = message.isAnswered
    }
}

enum CoordinationCommand {
    static let help = String(localized: """

    heka message send --to parent|user|UUID [--kind info|question|done|blocked] [--thread UUID] [--nudge] (-- TEXT… | --stdin)
    heka message inbox [--terminal UUID] [--unread] [--thread UUID]
    heka message wait [--from parent|user|UUID] [--kind KIND] [--timeout SECONDS]
    heka message reply --to MESSAGE_UUID [--nudge] (-- TEXT… | --stdin)
    heka ask [--to parent|user|UUID] [--timeout SECONDS] [--nudge] (-- QUESTION… | --stdin)
    heka task create --title TEXT [--depends-on UUID…] [--assign TERMINAL_UUID] [--gate]
    heka task list [--tree]
    heka task update UUID [--status pending|running|blocked|done|failed] [--note TEXT]
    heka task wait (UUID… | --all) [--any] [--timeout SECONDS]
    message, ask and task need a Heka terminal and stay in its environment. A terminal created from another terminal has it as its parent; any other terminal has the user.
    message send queues a message in the recipient’s inbox and returns at once. With --nudge, a one-line notice is also typed in the recipient’s terminal if it is an agent waiting for input (never into a working agent or a shell).
    message inbox lists the messages sent to this terminal (to a terminal it started with --terminal) and marks them read, oldest first. message wait blocks until a matching unread message arrives; it gives up after --timeout SECONDS (120 by default, 3,600 at most) with ok: false.
    ask sends a question and blocks until it is answered (600 seconds by default). Answer with message reply --to MESSAGE_UUID. A question to the user waits for their answer in Heka.
    A closed terminal ends the waits on it with ok: false and deletes its messages and tasks. Inboxes keep 200 messages or 256 KB, dropping the oldest read ones.
    task create adds a task to this terminal’s board, visible to the terminals it started. A task is ready once the tasks it depends on are done. A --gate task is only completed by the user in Heka.
    task wait returns once all the tasks (with --any, the first open one) are done or failed, and lists the tasks that became ready.
    """)

    static let textActions = ["message.send", "message.reply", "ask"]
    static let actions = ["message.send", "message.inbox", "message.wait", "message.reply", "ask",
                          "task.create", "task.list", "task.update", "task.wait"]
    static let waitingActions = ["message.wait", "task.wait", "ask"]

    static func handles(_ arguments: [String]) -> Bool {
        guard let first = arguments.first else { return false }
        return first == "ask" || (arguments.count >= 2 && ["message", "task"].contains(first))
    }

    static func parse(_ arguments: [String], into base: BridgeRequest) throws -> BridgeRequest {
        var request = base
        request.projectID = nil
        request.worktreeID = nil
        let isAsk = arguments[0] == "ask"
        let action = isAsk ? "ask" : arguments[0] + "." + arguments[1]
        guard actions.contains(action) else { throw WorkspaceError(message: String(localized: "Unknown command. See heka --help.")) }
        request.action = action
        var coordination = CoordinationRequest()
        var readsInput = false
        var index = isAsk ? 1 : 2
        if action == "task.update" {
            guard index < arguments.count, let id = UUID(uuidString: arguments[index]) else {
                throw WorkspaceError(message: String(localized: "Specify the task: heka task update TASK_UUID --status … (see heka task list)."))
            }
            coordination.taskIDs = [id]
            index += 1
        }
        while index < arguments.count {
            let option = arguments[index]
            if textActions.contains(action) {
                if option == "--" {
                    request.text = arguments.dropFirst(index + 1).joined(separator: " ")
                    break
                }
                if option == "--stdin" { readsInput = true; index += 1; continue }
                if option == "--nudge" { coordination.nudge = true; index += 1; continue }
            }
            if let flag = flag(option, action: action) {
                flag(&coordination)
                index += 1
                continue
            }
            if action == "task.wait", let id = UUID(uuidString: option) {
                coordination.taskIDs = (coordination.taskIDs ?? []) + [id]
                index += 1
                continue
            }
            guard index + 1 < arguments.count else { throw WorkspaceError(message: String(localized: "Missing value for \(option).")) }
            try apply(option, value: arguments[index + 1], action: action, to: &request, coordination: &coordination)
            index += 2
            while action == "task.create", option == "--depends-on", index < arguments.count, let id = UUID(uuidString: arguments[index]) {
                coordination.dependsOn = (coordination.dependsOn ?? []) + [id]
                index += 1
            }
        }
        try finish(&request, coordination: coordination, readsInput: readsInput)
        return request
    }

    static func oneLine(_ name: String) -> String {
        let cleaned = name.unicodeScalars.map { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format ? " " : String($0) }.joined()
        return String(cleaned.trimmingCharacters(in: .whitespaces).prefix(40))
    }

    private static func flag(_ option: String, action: String) -> ((inout CoordinationRequest) -> Void)? {
        switch (action, option) {
        case ("message.inbox", "--unread"): { $0.unread = true }
        case ("task.create", "--gate"): { $0.gate = true }
        case ("task.list", "--tree"): { $0.tree = true }
        case ("task.wait", "--all"): { $0.all = true }
        case ("task.wait", "--any"): { $0.returnsOnFirst = true }
        default: nil
        }
    }

    private static func apply(_ option: String, value: String, action: String, to request: inout BridgeRequest,
                              coordination: inout CoordinationRequest) throws {
        switch (action, option) {
        case ("message.send", "--to"), ("ask", "--to"): coordination.peer = try peer(value, option: option)
        case ("message.wait", "--from"): coordination.peer = try peer(value, option: option)
        case ("message.reply", "--to"):
            guard let id = UUID(uuidString: value) else {
                throw WorkspaceError(message: String(localized: "--to needs a message UUID (see heka message inbox)."))
            }
            coordination.messageID = id
        case ("message.send", "--thread"), ("message.inbox", "--thread"), ("ask", "--thread"):
            guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid thread UUID.")) }
            coordination.thread = id
        case ("message.send", "--kind"):
            guard let kind = CoordinationMessage.Kind(rawValue: value), CoordinationMessage.Kind.sendable.contains(kind) else {
                throw WorkspaceError(message: String(localized: "Unknown kind: \(value). Use info, question, done or blocked."))
            }
            coordination.kind = kind
        case ("message.wait", "--kind"):
            guard let kind = CoordinationMessage.Kind(rawValue: value) else {
                throw WorkspaceError(message: String(localized: "Unknown kind: \(value). Use info, question, done, blocked or reply."))
            }
            coordination.kind = kind
        case ("message.inbox", "--terminal"):
            guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid terminal UUID.")) }
            request.terminalID = id
        case (_, "--timeout") where waitingActions.contains(action):
            guard let seconds = Double(value) else { throw BridgeRequest.invalidSeconds(option: option) }
            request.timeoutSeconds = seconds
        case ("task.create", "--title"): coordination.title = value
        case ("task.create", "--depends-on"):
            guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid task UUID: \(value).")) }
            coordination.dependsOn = (coordination.dependsOn ?? []) + [id]
        case ("task.create", "--assign"):
            guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid terminal UUID.")) }
            coordination.assignee = id
        case ("task.update", "--status"):
            guard let status = CoordinationTask.Status(rawValue: value) else {
                throw WorkspaceError(message: String(localized: "Unknown status: \(value). Use pending, running, blocked, done or failed."))
            }
            coordination.status = status
        case ("task.update", "--note"): coordination.note = value
        default: throw WorkspaceError(message: String(localized: "Unknown option: \(option)"))
        }
    }

    private static func peer(_ value: String, option: String) throws -> String {
        guard ["parent", "user"].contains(value) || UUID(uuidString: value) != nil else {
            throw WorkspaceError(message: String(localized: "\(option) needs parent, user or a terminal UUID (see heka list)."))
        }
        return value
    }

    private static func finish(_ request: inout BridgeRequest, coordination: CoordinationRequest, readsInput: Bool) throws {
        var coordination = coordination
        if textActions.contains(request.action) {
            if readsInput, request.text != nil {
                throw WorkspaceError(message: String(localized: "Use either --stdin or text after --, not both."))
            }
            if !readsInput, request.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                throw WorkspaceError(message: String(localized: "Nothing to send: add the text after -- or use --stdin."))
            }
        }
        switch request.action {
        case "message.send":
            guard coordination.peer != nil else {
                throw WorkspaceError(message: String(localized: "Specify the recipient: --to parent, user or a terminal UUID."))
            }
            coordination.kind = coordination.kind ?? .info
        case "ask":
            coordination.peer = coordination.peer ?? "parent"
        case "message.reply":
            guard coordination.messageID != nil else {
                throw WorkspaceError(message: String(localized: "Specify the message to answer: --to MESSAGE_UUID (see heka message inbox)."))
            }
        case "task.create":
            guard coordination.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                throw WorkspaceError(message: String(localized: "A task title is required: --title TEXT."))
            }
        case "task.update":
            guard coordination.status != nil || coordination.note != nil else {
                throw WorkspaceError(message: String(localized: "Nothing to change: add --status or --note."))
            }
        case "task.wait":
            let named = coordination.taskIDs != nil
            if named == (coordination.all == true) {
                throw WorkspaceError(message: named ? String(localized: "Use either task UUIDs or --all, not both.")
                                                    : String(localized: "Name the tasks to wait for, or use --all."))
            }
        default: break
        }
        request.coordination = coordination
        try request.validate()
    }
}

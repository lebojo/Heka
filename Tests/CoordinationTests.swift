import Foundation

@MainActor enum CoordinationTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    static func fails(_ message: String, containing fragment: String, _ operation: () throws -> Void) throws {
        do {
            try operation()
        } catch let error as WorkspaceError {
            try require(error.message.contains(fragment), "\(message): got “\(error.message)”")
            return
        }
        throw WorkspaceError(message: "FAIL: \(message): no error")
    }

    static func run(in root: URL) async throws {
        try parsing()
        try messages()
        try limits()
        try tasks()
        try cleanup()
        try await persistence(in: root)
        try await waiting(in: root)
        try performance()
    }

    static func parsing() throws {
        let caller = UUID(), other = UUID(), message = UUID(), task = UUID(), thread = UUID()
        let env = ["HEKA_TERMINAL_ID": caller.uuidString, "HEKA_PROJECT_ID": UUID().uuidString]
        func parse(_ arguments: [String]) throws -> BridgeRequest { try AgentCLI.parse(arguments, environment: env) }
        let hostile = "Run $(touch /tmp/x) `id` --stdin"
        let send = try parse(["message", "send", "--to", other.uuidString, "--kind", "done", "--thread", thread.uuidString, "--nudge", "--", "Run", "$(touch /tmp/x)", "`id`", "--stdin"])
        try require(send.action == "message.send" && send.text == hostile && send.callerTerminalID == caller && send.projectID == nil
                    && send.coordination?.peer == other.uuidString && send.coordination?.kind == .done && send.coordination?.thread == thread
                    && send.coordination?.nudge == true, "message send parses its options and keeps the text as data")
        try require(AgentCLI.takesStandardInput("message.send") && AgentCLI.takesStandardInput("ask") && AgentCLI.takesStandardInput("message.reply")
                    && !AgentCLI.takesStandardInput("task.create"), "Message commands read the standard input")
        let defaults = try parse(["message", "send", "--to", "parent", "--stdin"])
        try require(defaults.coordination?.kind == .info && defaults.text == nil, "A message is an info by default and --stdin leaves the text to the command")
        let inbox = try parse(["message", "inbox", "--terminal", other.uuidString, "--unread", "--thread", thread.uuidString])
        try require(inbox.terminalID == other && inbox.coordination?.unread == true && inbox.coordination?.thread == thread, "message inbox parses its filters")
        let wait = try parse(["message", "wait", "--from", "user", "--kind", "reply", "--timeout", "30"])
        try require(wait.coordination?.peer == "user" && wait.coordination?.kind == .reply && wait.timeoutSeconds == 30 && wait.responseTimeout == 60,
                    "message wait parses its filters and extends the reply timeout like terminal wait")
        let reply = try parse(["message", "reply", "--to", message.uuidString, "--", "Yes"])
        try require(reply.coordination?.messageID == message && reply.text == "Yes", "message reply targets a message")
        let ask = try parse(["ask", "--", "Which", "database?"])
        try require(ask.action == "ask" && ask.coordination?.peer == "parent" && ask.text == "Which database?" && ask.responseTimeout == CoordinationWait.askTimeout + 30,
                    "ask goes to the parent by default and waits for its answer")
        let create = try parse(["task", "create", "--title", "Write tests", "--depends-on", task.uuidString, "--depends-on", message.uuidString, "--assign", other.uuidString])
        try require(create.coordination?.dependsOn == [task, message] && create.coordination?.assignee == other && create.coordination?.gate == nil, "task create repeats --depends-on")
        let gate = try parse(["task", "create", "--title", "Ship?", "--gate"])
        try require(gate.coordination?.gate == true, "task create --gate")
        let update = try parse(["task", "update", task.uuidString, "--status", "done", "--note", "All green"])
        try require(update.coordination?.taskIDs == [task] && update.coordination?.status == .done && update.coordination?.note == "All green", "task update parses the status and note")
        let list = try parse(["task", "list", "--tree"])
        try require(list.coordination?.tree == true && list.responseTimeout == 120, "task list --tree")
        let waitTasks = try parse(["task", "wait", task.uuidString, message.uuidString, "--any", "--timeout", "10"])
        try require(waitTasks.coordination?.taskIDs == [task, message] && waitTasks.coordination?.returnsOnFirst == true && waitTasks.responseTimeout == 40, "task wait takes ids")
        let everything = try parse(["task", "wait", "--all"])
        try require(everything.coordination?.all == true && everything.coordination?.taskIDs == nil, "task wait --all")
        let encoded = try JSONDecoder().decode(BridgeRequest.self, from: JSONEncoder().encode(send))
        try require(encoded.coordination?.peer == send.coordination?.peer && encoded.text == hostile, "A coordination request survives the mailbox encoding")
        for invalid in [["message"], ["message", "send", "--stdin"], ["message", "send", "--to", "nobody", "--", "x"], ["message", "send", "--to", "parent"],
                        ["message", "send", "--to", "parent", "--kind", "reply", "--", "x"], ["message", "send", "--to", "parent", "--stdin", "--", "x"],
                        ["message", "send", "--to", "parent", "--thread", "bad", "--", "x"], ["message", "send", "--to", "parent", "--", "  "],
                        ["message", "wait", "--timeout", "0"], ["message", "wait", "--timeout", "99999"], ["message", "wait", "--timeout", "x"], ["message", "wait", "--from", "x"],
                        ["message", "inbox", "--terminal", "bad"], ["message", "reply", "--", "x"], ["message", "reply", "--to", "bad", "--", "x"], ["ask", "--timeout"],
                        ["task", "create"], ["task", "create", "--title", " "], ["task", "create", "--title", "x", "--depends-on", "bad"], ["task", "create", "--title", "x", "--bogus", "1"],
                        ["task", "update"], ["task", "update", "bad", "--status", "done"], ["task", "update", task.uuidString], ["task", "update", task.uuidString, "--status", "finished"],
                        ["task", "wait"], ["task", "wait", "--all", task.uuidString], ["task", "wait", "bad"], ["task", "bogus"]] {
            do { _ = try parse(invalid); throw WorkspaceError(message: "FAIL: accepted \(invalid)") }
            catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL"), "Reject \(invalid)") }
        }
        print("PASS coordination CLI parsing")
    }

    static func messages() throws {
        let parent = UUID(), child = UUID(), sibling = UUID()
        var state = CoordinationState()
        let question = try state.send(from: child, to: parent, kind: .question, text: "Which database?")
        try require(question.thread == question.id && !question.isRead && state.inbox(of: parent).map(\.id) == [question.id] && state.inbox(of: child).isEmpty,
                    "A message lands in the recipient’s inbox and starts a thread")
        try require(state.nextUnread(for: parent, from: .terminal(child), kinds: [.question])?.id == question.id
                    && state.nextUnread(for: parent, from: .terminal(sibling)) == nil && state.nextUnread(for: parent, from: .user) == nil
                    && state.nextUnread(for: parent, kinds: [.done]) == nil, "A wait filters by sender and kind")
        try fails("Reply to a message of another inbox", containing: "not found") { _ = try state.reply(to: question.id, from: sibling, text: "x") }
        try fails("Reply to nothing", containing: "not found") { _ = try state.reply(to: UUID(), from: parent, text: "x") }
        try fails("Empty text", containing: "empty") { _ = try state.send(from: child, to: parent, kind: .info, text: " \n ") }
        try fails("Oversized text", containing: "too long") { _ = try state.send(from: child, to: parent, kind: .info, text: String(repeating: "x", count: CoordinationState.maximumTextBytes + 1)) }
        let answer = try state.reply(to: question.id, from: parent, text: "Postgres")
        try require(answer.thread == question.thread && answer.replyTo == question.id && answer.to == child && answer.kind == .reply, "A reply joins the thread of its question")
        try require(state.answer(to: question.id, for: child)?.id == answer.id && state.answer(to: question.id, for: parent) == nil, "The asker finds the answer to its question")
        try require(state.inbox(of: parent).first?.isAnswered == true && state.inbox(of: parent).first?.isRead == true, "Answering marks the question answered and read")
        try fails("Answer twice", containing: "already answered") { _ = try state.reply(to: question.id, from: parent, text: "again") }
        try require(state.inbox(of: child, unread: true).count == 1 && state.inbox(of: child, thread: question.thread).count == 1 && state.inbox(of: child, thread: UUID()).isEmpty, "inbox filters")
        state.markRead([answer.id], in: child)
        try require(state.inbox(of: child, unread: true).isEmpty, "Reading marks messages")

        let toUser = try state.send(from: child, to: nil, kind: .question, text: "Deploy?")
        let info = try state.send(from: child, to: nil, kind: .info, text: "FYI")
        try require(state.attention == [child: 1] && info.isRead && !toUser.isRead && toUser.awaitsReply, "A question to the user counts as attention, an info doesn’t")
        try require(state.inbox(of: child, unread: true).isEmpty, "Messages to the user stay out of the sender’s inbox")
        let human = try state.reply(to: toUser.id, from: nil, text: "Yes")
        try require(human.from == nil && human.to == child && state.answer(to: toUser.id, for: child)?.id == human.id && state.attention.isEmpty, "The user answers a question")
        let aimed = try state.send(from: child, to: parent, kind: .question, text: "Not for the user")
        try fails("The user answers a question aimed at a terminal", containing: "not found") { _ = try state.reply(to: aimed.id, from: nil, text: "x") }
        try require(state.messages(involving: [child]).count == 6 && state.messages(involving: [sibling]).isEmpty, "The thread view lists the messages of the given terminals")

        let threaded = try state.send(from: parent, to: child, kind: .info, text: "More", thread: question.thread)
        try require(threaded.thread == question.thread, "A message can join an existing thread")
        let decoded = try JSONDecoder().decode(CoordinationState.self, from: JSONEncoder().encode(state))
        try require(decoded == state, "The state survives a JSON round trip")
        let report = CoordinationMessageReport(human)
        try require(report.from == "user" && report.to == child.uuidString && report.kind == "reply", "Reports name the user")
        try require(CoordinationCommand.oneLine("A\nB\u{1b}[31m\tC") == "A B [31m C", "Terminal names are flattened to one line before typing a notice")
        print("PASS coordination messages and threads")
    }

    static func limits() throws {
        let from = UUID(), to = UUID()
        var state = CoordinationState()
        for index in 0..<CoordinationState.mailboxMessageLimit { _ = try state.send(from: from, to: to, kind: .info, text: "m\(index)") }
        try fails("An inbox full of unread messages", containing: "full of unread") { _ = try state.send(from: from, to: to, kind: .info, text: "overflow") }
        try require(state.inbox(of: to).count == CoordinationState.mailboxMessageLimit, "A refused message isn’t stored")
        state.markRead([state.inbox(of: to)[5].id, state.inbox(of: to)[2].id], in: to)
        _ = try state.send(from: from, to: to, kind: .info, text: "fits")
        let texts = state.inbox(of: to).map(\.text)
        try require(texts.count == CoordinationState.mailboxMessageLimit && !texts.contains("m2") && texts.contains("m5") && texts.last == "fits",
                    "The oldest read message makes room")
        try require(texts.contains("m0") && texts.contains("m1"), "Unread messages are kept")

        var bytes = CoordinationState()
        let chunk = String(repeating: "x", count: CoordinationState.maximumTextBytes)
        for _ in 0..<(CoordinationState.mailboxByteLimit / CoordinationState.maximumTextBytes) { _ = try bytes.send(from: from, to: to, kind: .info, text: chunk) }
        try fails("The byte budget", containing: "full of unread") { _ = try bytes.send(from: from, to: to, kind: .info, text: "one more") }
        try require(bytes.inbox(of: to).reduce(0) { $0 + $1.text.utf8.count } <= CoordinationState.mailboxByteLimit, "A mailbox stays under its byte budget")

        var user = CoordinationState()
        for index in 0..<CoordinationState.mailboxMessageLimit { _ = try user.send(from: from, to: nil, kind: .question, text: "q\(index)") }
        try fails("Too many pending questions to the user", containing: "unanswered questions") { _ = try user.send(from: from, to: nil, kind: .question, text: "q") }
        let pending = user.mailboxes[from]![0].id
        _ = try user.reply(to: pending, from: nil, text: "answer")
        try require(user.inbox(of: from).last?.text == "answer" && user.attention[from] == CoordinationState.mailboxMessageLimit - 1,
                    "The user can answer when a terminal has filled its mailbox with questions")

        var oversized = CoordinationState()
        oversized.mailboxes[to] = (0..<(CoordinationState.mailboxMessageLimit + 20)).map { CoordinationMessage(thread: UUID(), from: from, to: to, kind: .info, text: "\($0)") }
        try require(oversized.sanitized().mailboxes[to]?.count == CoordinationState.mailboxMessageLimit, "A file with too many messages is cut on load")
        print("PASS coordination caps and eviction")
    }

    static func tasks() throws {
        let boss = UUID(), worker = UUID(), outsider = UUID(), sibling = UUID()
        var state = CoordinationState()
        state.parents[worker] = boss
        state.parents[sibling] = boss
        let build = try state.createTask(board: boss, title: "  Build \n app ", assignee: worker)
        try require(build.title == "Build app" && build.ready == true && build.status == .pending, "A task without dependencies is ready")
        let test = try state.createTask(board: boss, title: "Test", dependsOn: [build.id, build.id], assignee: worker)
        try require(test.dependsOn == [build.id] && test.ready == false && test.assignee == worker, "A task waits for its dependencies; duplicates collapse")
        let approval = try state.createTask(board: boss, title: "Release?", dependsOn: [test.id], isGate: true)
        try fails("Unknown dependency", containing: "Unknown task") { _ = try state.createTask(board: boss, title: "x", dependsOn: [UUID()]) }
        try fails("A dependency of another board", containing: "Unknown task") { _ = try state.createTask(board: worker, title: "x", dependsOn: [build.id]) }
        try fails("Empty title", containing: "title is required") { _ = try state.createTask(board: boss, title: " ") }
        try fails("Long title", containing: "too long") { _ = try state.createTask(board: boss, title: String(repeating: "t", count: 300)) }
        try fails("Assigned gate", containing: "can’t be assigned") { _ = try state.createTask(board: boss, title: "g", assignee: worker, isGate: true) }
        try require(state.tasks(visibleTo: worker).map(\.id) == [build.id, test.id, approval.id], "A board is visible to the children of its terminal")
        try require(state.tasks(visibleTo: outsider).isEmpty && state.task(build.id, visibleTo: outsider) == nil, "Another terminal doesn’t see the board")
        try require(state.tasks(visibleTo: boss).map(\.ready) == [true, false, false], "Readiness follows the dependencies")

        try fails("Start before the dependencies are done", containing: "isn’t ready") { _ = try state.updateTask(test.id, by: worker, status: .running) }
        try fails("Another terminal updates the task", containing: "not found") { _ = try state.updateTask(build.id, by: outsider, status: .done) }
        try fails("A child that is neither creator nor assignee", containing: "Only the terminal that created") { _ = try state.updateTask(build.id, by: sibling, status: .done) }
        try fails("An agent completes a gate", containing: "decision gate") { _ = try state.updateTask(approval.id, by: worker, status: .done) }
        _ = try state.updateTask(build.id, by: worker, status: .running, note: "compiling")
        try require(state.tasks(visibleTo: boss).first?.ready == false && state.task(build.id, visibleTo: boss)?.note == "compiling", "A running task isn’t ready")
        let finished = try state.updateTask(build.id, by: worker, status: .done)
        try require(finished.status == .done && state.newlyReady(after: [build.id]).map(\.id) == [test.id], "Finishing a task unblocks its dependents")
        try require(state.attention.isEmpty, "A gate waits for its dependencies before asking")
        try require(state.failedDependency(of: test) == nil, "A done dependency is not a failure")
        _ = try state.updateTask(test.id, by: worker, status: .done)
        try require(state.attention == [boss: 1], "A ready gate counts as attention for its board")
        try fails("Approve with a failed dependency", containing: "isn’t ready") {
            var broken = state
            _ = try broken.updateTask(test.id, by: worker, status: .failed)
            _ = try broken.decideGate(approval.id, approved: true)
        }
        var failing = state
        _ = try failing.updateTask(test.id, by: worker, status: .failed)
        let downstream = try failing.createTask(board: boss, title: "Deploy", dependsOn: [approval.id])
        try require(failing.failedDependency(of: downstream)?.dependency.title == "Test" && failing.failedDependency(of: downstream)?.task.title == "Release?", "A failed dependency is found through the chain")
        let rejected = try { () throws -> CoordinationTask in var copy = state; return try copy.decideGate(approval.id, approved: false, note: "Not today") }()
        try require(rejected.status == .failed && rejected.note == "Not today", "A rejected gate fails with the human’s note")
        let approved = try state.decideGate(approval.id, approved: true)
        try require(approved.status == .done && state.attention.isEmpty, "An approved gate is done")
        try fails("Decide twice", containing: "already decided") { _ = try state.decideGate(approval.id, approved: true) }
        try fails("A task that isn’t a gate", containing: "no longer exists") { _ = try state.decideGate(build.id, approved: true) }
        let tree = state.tree(of: boss) { $0 == worker ? "Worker" : "?" }.split(separator: "\n").map(String.init)
        try require(tree.count == 3 && tree[0].hasPrefix("[done] Build app") && tree[1].hasPrefix("  [done] Test → Worker") && tree[2].hasPrefix("    [done] Release? (gate)"), "The tree indents dependents")

        var diamond = CoordinationState()
        let root = try diamond.createTask(board: boss, title: "root")
        let left = try diamond.createTask(board: boss, title: "left", dependsOn: [root.id])
        let right = try diamond.createTask(board: boss, title: "right", dependsOn: [root.id])
        _ = try diamond.createTask(board: boss, title: "join", dependsOn: [left.id, right.id])
        let lines = diamond.tree(of: boss) { _ in "" }.split(separator: "\n")
        try require(lines.count == 5 && lines.last?.hasSuffix("(see above)") == true, "A task with two dependencies is shown once in full")

        var full = CoordinationState()
        var ids: [UUID] = []
        for index in 0..<CoordinationState.boardTaskLimit { ids.append(try full.createTask(board: boss, title: "t\(index)").id) }
        try fails("A board full of unfinished tasks", containing: "board is full") { _ = try full.createTask(board: boss, title: "overflow") }
        _ = try full.updateTask(ids[0], by: boss, status: .done)
        _ = try full.createTask(board: boss, title: "fits")
        try require(full.boards[boss]?.count == CoordinationState.boardTaskLimit && full.task(ids[0], visibleTo: boss) == nil, "A finished task makes room")
        print("PASS coordination task DAG, readiness and gates")
    }

    static func cleanup() throws {
        let boss = UUID(), worker = UUID(), grandchild = UUID(), alive = UUID()
        var state = CoordinationState()
        state.parents = [worker: boss, grandchild: worker]
        let mine = try state.createTask(board: boss, title: "mine", assignee: worker)
        _ = try state.updateTask(mine.id, by: boss, status: .running)
        _ = try state.createTask(board: worker, title: "theirs")
        _ = try state.send(from: worker, to: boss, kind: .done, text: "done")
        _ = try state.send(from: boss, to: worker, kind: .info, text: "go")
        try require(state.descendants(of: boss) == [worker, grandchild] && state.hasActivity(for: grandchild) && !state.hasActivity(for: alive), "Descendants follow the parent links")
        try require(state.removeTerminals(notIn: [boss, grandchild, alive]) == [worker], "Closing a terminal reports what was removed")
        try require(state.parents.isEmpty && state.mailboxes[worker] == nil && state.boards[worker] == nil, "A closed terminal loses its mailbox, board and parent links")
        try require(state.boards[boss]?.first?.assignee == nil && state.boards[boss]?.first?.status == .failed && state.boards[boss]?.first?.note != nil,
                    "A task whose assignee closed fails with an explanation")
        try require(state.removeTerminals(notIn: [boss, grandchild, alive]).isEmpty, "Nothing is removed twice")
        print("PASS coordination cleanup of closed terminals")
    }

    static func persistence(in root: URL) async throws {
        let directory = root.appendingPathComponent("coordination", isDirectory: true)
        let empty = CoordinationStore(directory: directory)
        try require(!FileManager.default.fileExists(atPath: directory.path) && empty.waitingCount == 0 && !empty.hasUnsavedChanges && empty.attention.isEmpty,
                    "An unused store writes nothing and has no waiter")
        let asker = UUID(), parent = UUID()
        let question = try empty.mutate { try $0.send(from: asker, to: nil, kind: .question, text: "Deploy?") }
        let task = try empty.mutate { try $0.createTask(board: parent, title: "Review", isGate: true) }
        empty.mutate { $0.parents[asker] = parent }
        try require(empty.attention == [asker: 1, parent: 1] && empty.hasUnsavedChanges, "A mutation updates the badges and is saved later")
        try await empty.flush()
        try require(!empty.hasUnsavedChanges && empty.persistenceError == nil, "Flushing saves")
        let reloaded = CoordinationStore(directory: directory)
        try require(reloaded.state == empty.state && reloaded.attention == [asker: 1, parent: 1] && reloaded.state.inbox(of: asker).isEmpty
                    && reloaded.state.mailboxes[asker]?.first?.id == question.id && reloaded.state.boards[parent]?.first?.id == task.id, "A pending question and a gate survive a relaunch")
        let file = directory.appendingPathComponent(CoordinationStore.fileName)
        let json = try String(contentsOf: file, encoding: .utf8)
        try require(json.contains(asker.uuidString) && !json.contains("\"ready\""), "The file is keyed by terminal and doesn’t store derived data")

        var newer = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        newer["version"] = 2
        try JSONSerialization.data(withJSONObject: newer).write(to: file)
        let refused = CoordinationStore(directory: directory)
        try require(refused.state.isEmpty && refused.loadNotice?.contains("newer version") == true
                    && FileManager.default.fileExists(atPath: directory.appendingPathComponent("coordination.unreadable.json").path) && !FileManager.default.fileExists(atPath: file.path),
                    "A file from a newer version is set aside, not overwritten")
        try Data("not json".utf8).write(to: file)
        let corrupt = CoordinationStore(directory: directory)
        try require(corrupt.state.isEmpty && corrupt.loadNotice != nil, "A corrupt file is set aside with a notice")
        let blocked = root.appendingPathComponent("not-a-folder")
        try Data().write(to: blocked)
        let unwritable = CoordinationStore(directory: blocked)
        unwritable.mutate { $0.parents[asker] = parent }
        var saveFailed = false
        do { try await unwritable.flush() } catch { saveFailed = true }
        try require(saveFailed, "A failed save is reported")
        try require(unwritable.persistenceError != nil && unwritable.hasUnsavedChanges, "A failed save stays visible and keeps the changes pending")

        let store = CoordinationStore(directory: root.appendingPathComponent("prune", isDirectory: true))
        store.mutate { $0.parents[asker] = parent }
        store.prune(keeping: [asker, parent])
        try require(store.state.parents[asker] == parent, "Pruning keeps open terminals")
        store.prune(keeping: [asker])
        try require(store.state.isEmpty, "Pruning removes closed terminals")
        print("PASS coordination persistence")
    }

    static func waiting(in root: URL) async throws {
        let store = CoordinationStore(directory: root.appendingPathComponent("waiting", isDirectory: true))
        let asker = UUID(), parent = UUID()
        let question = try store.mutate { try $0.send(from: asker, to: parent, kind: .question, text: "Which?") }
        let start = ContinuousClock.now
        let timedOut: CoordinationMessage? = await store.wait(timeout: 0.3) { store.state.answer(to: question.id, for: asker) }
        let waited = ContinuousClock.now - start
        try require(timedOut == nil && waited >= .milliseconds(290) && waited < .seconds(2) && store.waitingCount == 0, "A wait gives up at its timeout and leaves no waiter")
        let pending = Task { @MainActor in await store.wait(timeout: 30) { store.state.answer(to: question.id, for: asker) } }
        try await Task.sleep(for: .milliseconds(100))
        try require(store.waitingCount == 1, "A blocked wait holds a continuation, not a thread")
        let answeredAt = ContinuousClock.now
        try store.mutate { _ = try $0.reply(to: question.id, from: parent, text: "Postgres") }
        let answer = await pending.value
        try require(answer?.text == "Postgres" && ContinuousClock.now - answeredAt < .milliseconds(500) && store.waitingCount == 0, "An answer wakes the wait immediately")
        let cancelled = Task { @MainActor in await store.wait(timeout: 30) { () -> Int? in nil } }
        try await Task.sleep(for: .milliseconds(50))
        cancelled.cancel()
        let cancelStart = ContinuousClock.now
        _ = await cancelled.value
        try require(ContinuousClock.now - cancelStart < .milliseconds(500) && store.waitingCount == 0, "Cancelling a wait releases it")
        let ready = await store.wait(timeout: 0) { 7 }
        try require(ready == 7, "A condition already true returns without waiting")
        store.prune(keeping: [asker])
        try require(store.state.mailboxes[parent] == nil, "Closing the recipient removes the question it held")
        print("PASS coordination waits")
    }

    static func performance() throws {
        let terminals = (0..<50).map { _ in UUID() }
        var state = CoordinationState()
        let build = ContinuousClock.now
        for (index, terminal) in terminals.enumerated() {
            for message in 0..<CoordinationState.mailboxMessageLimit {
                _ = try state.send(from: terminals[(index + 1) % terminals.count], to: terminal, kind: message % 7 == 0 ? .question : .info, text: "message \(message) of \(index)", thread: nil)
            }
        }
        let filling = ContinuousClock.now - build
        let total = state.mailboxes.values.reduce(0) { $0 + $1.count }
        try require(total == 10_000, "Ten thousand messages are stored")
        let inboxStart = ContinuousClock.now
        var found = 0
        for _ in 0..<200 { found += state.inbox(of: terminals[7], unread: true).count + (state.nextUnread(for: terminals[7], kinds: [.done]) == nil ? 0 : 1) }
        let inbox = (ContinuousClock.now - inboxStart) / 200
        let overviewStart = ContinuousClock.now
        let threads = state.messages(involving: Set(terminals.prefix(10))).count
        let allMessages = ContinuousClock.now - overviewStart
        let attentionStart = ContinuousClock.now
        _ = state.attention
        let attention = ContinuousClock.now - attentionStart
        try require(found == 200 * CoordinationState.mailboxMessageLimit && threads > 0, "The benchmark queried real data")
        try require(inbox < .milliseconds(2) && allMessages < .milliseconds(200) && attention < .milliseconds(50), "Message queries stay fast: inbox \(inbox), thread view \(allMessages), badges \(attention)")

        var board = CoordinationState()
        let owners = (0..<5).map { _ in UUID() }
        let tasksStart = ContinuousClock.now
        for owner in owners {
            var previous: [UUID] = []
            for index in 0..<CoordinationState.boardTaskLimit {
                let task = try board.createTask(board: owner, title: "task \(index)", dependsOn: Array(previous.suffix(index % 3)))
                previous.append(task.id)
            }
        }
        let creating = ContinuousClock.now - tasksStart
        let readyStart = ContinuousClock.now
        var ready = 0
        for _ in 0..<100 { ready += board.tasks(visibleTo: owners[0]).filter { $0.ready == true }.count }
        let readiness = (ContinuousClock.now - readyStart) / 100
        let treeStart = ContinuousClock.now
        let rendered = board.tree(of: owners[0]) { _ in "" }
        let tree = ContinuousClock.now - treeStart
        try require(ready > 0 && !rendered.isEmpty && board.boards.values.reduce(0) { $0 + $1.count } == 1_000, "The benchmark ran on a thousand tasks")
        try require(readiness < .milliseconds(5) && tree < .milliseconds(100), "Task readiness stays fast: \(readiness) per board, tree \(tree)")
        print("BENCH coordination 10,000 messages: fill \(filling), unread inbox \(inbox), thread view \(allMessages), badges \(attention); 1,000 tasks: create \(creating), readiness \(readiness) per board, tree \(tree)")
        print("PASS coordination benchmarks")
    }
}

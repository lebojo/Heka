import Foundation

@MainActor enum CoordinationBridgeTests {
    static func run(root: URL) async throws {
        let directory = root.appendingPathComponent("coordination-bridge", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let workspaceID = UUID(), environmentID = UUID()
        let main = Project(url: directory.appendingPathComponent("main"), terminals: [TerminalRecord(name: "Boss"), TerminalRecord(name: "Worker")])
        let local = Project(url: directory.appendingPathComponent("local"), terminals: [TerminalRecord(name: "Personal")], workspaceID: workspaceID)
        let container = Project(url: directory.appendingPathComponent("container"), terminals: [TerminalRecord(name: "Boxed")], environmentID: environmentID)
        let file = directory.appendingPathComponent("workspace.json")
        try WorkspaceDisk.save(Workspace(projects: [main, local, container]), to: file)
        let store = WorkspaceStore(fileURL: file)
        let boss = main.worktrees[0].terminals[0].id, worker = main.worktrees[0].terminals[1].id
        let personal = local.worktrees[0].terminals[0].id, boxed = container.worktrees[0].terminals[0].id
        let service = CoordinationService(store: store, sendNotice: { _, _ in "Not nudged: test" })
        service.adopt(worker, by: boss)
        let host = BridgeScope.host
        let containerScope = BridgeScope(environmentID: environmentID, pathMap: .identity)

        func request(_ arguments: [String], from caller: UUID?) throws -> BridgeRequest {
            let environment = caller.map { ["HEKA_TERMINAL_ID": $0.uuidString] } ?? [:]
            let parsed = try AgentCLI.parse(arguments, environment: environment)
            let mailbox = try JSONDecoder().decode(BridgeRequest.self, from: JSONEncoder().encode(parsed))
            try mailbox.validate()
            return mailbox
        }
        func run(_ arguments: [String], from caller: UUID?, in scope: BridgeScope) async throws -> BridgeResponse {
            try await service.execute(try request(arguments, from: caller), scope: scope)
        }
        func refusal(_ arguments: [String], from caller: UUID?, in scope: BridgeScope) async throws -> String {
            do { _ = try await run(arguments, from: caller, in: scope) } catch let error as WorkspaceError { return error.message }
            throw WorkspaceError(message: "FAIL: accepted \(arguments)")
        }

        let sent = try await run(["message", "send", "--to", worker.uuidString, "--", "Run $(id) now"], from: boss, in: host)
        try StoreTests.require(sent.ok && sent.sent?.text == "Run $(id) now" && sent.nudged == nil, "A message reaches a terminal of the same scope as data, without a nudge")
        let inbox = try await run(["message", "inbox"], from: worker, in: host)
        try StoreTests.require(inbox.inbox?.map(\.text) == ["Run $(id) now"], "The recipient reads it from its inbox")
        let nudged = try await run(["message", "send", "--to", worker.uuidString, "--nudge", "--", "ping"], from: boss, in: host)
        try StoreTests.require(nudged.ok && nudged.nudged == false && nudged.message?.hasPrefix("Not nudged: test") == true, "A refused nudge says why and still delivers the message")

        for (scope, caller, target, label) in [(host, boss, boxed, "a container"), (host, personal, boxed, "a container"),
                                               (containerScope, boxed, boss, "This Mac"), (containerScope, boxed, personal, "a local workspace")] {
            let message = try await refusal(["message", "send", "--to", target.uuidString, "--", "x"], from: caller, in: scope)
            try StoreTests.require(message.contains("among the terminals this one can reach"), "A terminal can’t message \(label): got “\(message)”")
            let assigned = try await refusal(["task", "create", "--title", "x", "--assign", target.uuidString], from: caller, in: scope)
            try StoreTests.require(assigned.contains("among the terminals this one can reach"), "A task can’t be assigned across \(label)")
            let inboxRefusal = try await refusal(["message", "inbox", "--terminal", target.uuidString], from: caller, in: scope)
            try StoreTests.require(inboxRefusal.contains("among the terminals this one can reach"), "An inbox of \(label) can’t be read")
        }
        let sibling = try await refusal(["task", "create", "--title", "x", "--assign", boss.uuidString], from: worker, in: host)
        try StoreTests.require(sibling.contains("only be assigned to a terminal this one started"), "A task is only assigned to a terminal that sees the board")
        let outside = try await refusal(["message", "inbox"], from: nil, in: host)
        try StoreTests.require(outside.contains("Run this command from a Heka terminal"), "Outside a Heka terminal the commands are refused with the next step")
        let foreign = try await refusal(["message", "inbox"], from: boxed, in: host)
        try StoreTests.require(foreign.contains("Run this command from a Heka terminal"), "A terminal of another scope can’t act as the caller")
        try StoreTests.require(store.coordination.state.inbox(of: personal).isEmpty && store.coordination.state.inbox(of: boxed).isEmpty, "Nothing leaked across scopes")
        let across = try await run(["message", "send", "--to", personal.uuidString, "--", "Hello"], from: boss, in: host)
        let received = try await run(["message", "inbox"], from: personal, in: host)
        try StoreTests.require(across.ok && received.inbox?.map(\.text) == ["Hello"], "Terminals of two workspaces of This Mac can message each other")

        let count = 60
        let writers = (0..<count).map { index in
            Task { try await run(["message", "send", "--to", worker.uuidString, "--", "message \(index)"], from: boss, in: host) }
        }
        for writer in writers { _ = try await writer.value }
        try await store.coordination.flush()
        let stored = try CoordinationStore.load(from: directory.appendingPathComponent(CoordinationStore.fileName))
        let texts = Set(stored.inbox(of: worker).map(\.text))
        try StoreTests.require((0..<count).allSatisfy { texts.contains("message \($0)") }, "Concurrent messages are all written to coordination.json")
        try StoreTests.require(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("coordination.json.tmp").path), "No half-written file is left")

        let shellParent = try await run(["ask", "--timeout", "1", "--", "Which port?"], from: worker, in: host)
        try StoreTests.require(!shellParent.ok && shellParent.message?.contains("went to the user’s inbox") == true && shellParent.terminalID == nil
                               && store.coordination.state.inbox(of: boss).allSatisfy { $0.text != "Which port?" }, "An ask to a parent that is a plain shell goes to the user and says so: \(String(describing: shellParent.message))")
        store.sessions.runningAgents = [boss: .claude]
        let started = ContinuousClock.now
        let expired = try await run(["ask", "--timeout", "1", "--", "Which database?"], from: worker, in: host)
        try StoreTests.require(!expired.ok && expired.reason == "timeout" && expired.message?.contains("stays pending") == true, "An unanswered ask times out and says the question stays pending")
        try StoreTests.require(ContinuousClock.now - started < .seconds(5) && store.coordination.waitingCount == 0, "A timed out ask leaves no waiter behind")
        let pending = store.coordination.state.inbox(of: boss, unread: true).first { $0.kind == .question }
        let late = try await run(["message", "reply", "--to", pending!.id.uuidString, "--", "Postgres"], from: boss, in: host)
        try StoreTests.require(late.ok, "A reply after the timeout is accepted")
        let afterwards = try await run(["message", "inbox", "--unread"], from: worker, in: host)
        try StoreTests.require(afterwards.inbox?.contains { $0.text == "Postgres" && $0.replyTo == pending?.id } == true, "The late answer waits in the asker’s inbox, never lost")

        let asking = Task { try await run(["ask", "--timeout", "60", "--", "Still there?"], from: worker, in: host) }
        try await Task.sleep(for: .milliseconds(300))
        try StoreTests.require(store.coordination.waitingCount == 1, "A blocked ask holds one waiter")
        store.closeTerminal(worker)
        let closed = try await asking.value
        try StoreTests.require(!closed.ok && closed.reason == "terminal-closed" && store.coordination.waitingCount == 0, "Closing the asker’s terminal ends its ask without a leaked waiter")
        let failedTask = try await run(["task", "create", "--title", "Build"], from: boss, in: host).tasks![0]
        let blocked = try await run(["task", "create", "--title", "Ship", "--depends-on", failedTask.id.uuidString], from: boss, in: host).tasks![0]
        _ = try await run(["task", "update", failedTask.id.uuidString, "--status", "failed"], from: boss, in: host)
        let waited = try await run(["task", "wait", blocked.id.uuidString, "--timeout", "30"], from: boss, in: host)
        try StoreTests.require(!waited.ok && waited.reason == "dependency-failed" && waited.message?.contains("“Build” failed") == true, "Waiting on a task whose dependency failed returns at once: \(String(describing: waited.message))")
        print("PASS coordination through the bridge request path")
    }
}

import Foundation

struct Failure: Error {
    let message: String
}

@main
enum ConversationTests {
    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw Failure(message: message) }
    }

    static func main() async throws {
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("heka-conversations-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let project = home.appendingPathComponent("My Project.v2", isDirectory: true)
        let other = home.appendingPathComponent("Other", isDirectory: true)
        let accented = home.appendingPathComponent("Développement", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let path = project.path

        let image = URL(filePath: "/tmp/Heka/PastedImages/A.png")
        try require(ConversationAgent.claude.prompt("Look", attaching: [image]) == "/tmp/Heka/PastedImages/A.png Look", "Claude takes image paths")
        try require(ConversationAgent.codex.prompt("", attaching: [image]) == "/tmp/Heka/PastedImages/A.png", "Codex takes a lone image path")
        try require(ConversationAgent.copilot.prompt("Look", attaching: [image, image]) == "@/tmp/Heka/PastedImages/A.png @/tmp/Heka/PastedImages/A.png Look", "Copilot mentions images")
        try require(ConversationAgent.openCode.prompt("Look", attaching: [image]) == "@/tmp/Heka/PastedImages/A.png Look", "OpenCode mentions images")
        try require(ConversationAgent.claude.prompt("Look", attaching: []) == "Look", "Prompt without images is unchanged")

        try require(ClaudeTranscript.directoryName(for: "/Users/me/My Project.v2") == "-Users-me-My-Project-v2", "Claude directory encoding")
        try require(ClaudeTranscript.directoryName(for: "/Users/me/🚀 é") == "-Users-me-----", "Claude replaces each UTF-16 unit like Claude Code")

        let claude = home.appendingPathComponent(".claude/projects/\(ClaudeTranscript.directoryName(for: path))", isDirectory: true)
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try write(claude.appendingPathComponent("titled.jsonl"), [
            #"{"type":"last-prompt","sessionId":"titled"}"#,
            #"{"type":"user","isMeta":true,"cwd":"\#(path)","message":{"role":"user","content":"<command-name>/init</command-name>"}}"#,
            #"{"type":"user","cwd":"\#(path)","message":{"role":"user","content":[{"type":"text","text":"Fix the\n  login bug"}]}}"#,
            #"{"type":"ai-title","aiTitle":"Login bug fix","sessionId":"titled"}"#
        ])
        try write(claude.appendingPathComponent("untitled.jsonl"), [
            #"{"type":"user","cwd":"\#(path)","message":{"role":"user","content":"Write the tests"}}"#
        ], partialLastLine: true)
        try write(claude.appendingPathComponent("empty.jsonl"), [
            #"{"type":"attachment","cwd":"\#(path)"}"#
        ])
        try write(claude.appendingPathComponent("collision.jsonl"), [
            #"{"type":"user","cwd":"\#(other.path)","message":{"role":"user","content":"Elsewhere"}}"#
        ])

        try write(claude.appendingPathComponent("renamed-after-ai.jsonl"), [
            #"{"type":"user","cwd":"\#(path)","message":{"role":"user","content":"Tidy the settings"}}"#,
            #"{"type":"ai-title","aiTitle":"Settings cleanup"}"#,
            #"{"type":"custom-title","customTitle":"My settings"}"#,
            #"{"type":"ai-title","aiTitle":"Later generated title"}"#
        ])
        try write(claude.appendingPathComponent("renamed-twice.jsonl"), [
            #"{"type":"user","cwd":"\#(path)","message":{"role":"user","content":"Draft the guide"}}"#,
            #"{"type":"custom-title","customTitle":"First name"}"#,
            #"{"type":"custom-title","customTitle":"Second name"}"#
        ])

        let codex = home.appendingPathComponent(".codex", isDirectory: true)
        let day = codex.appendingPathComponent("sessions/2026/10/28", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try write(day.appendingPathComponent("rollout-1-thread.jsonl"), [
            #"{"type":"session_meta","payload":{"id":"thread","session_id":"thread","cwd":"\#(path)","source":"cli"}}"#,
            ##"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"# AGENTS.md instructions"}]}}"##,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Refactor the sidebar"}]}}"#
        ])
        try write(day.appendingPathComponent("rollout-2-indexed.jsonl"), [
            #"{"type":"session_meta","payload":{"id":"indexed","cwd":"\#(path)","source":"vscode"}}"#
        ])
        try write(day.appendingPathComponent("rollout-3-child.jsonl"), [
            #"{"type":"session_meta","payload":{"id":"child","session_id":"thread","cwd":"\#(path)","source":{"subagent":{}}}}"#
        ])
        try write(day.appendingPathComponent("rollout-4-other.jsonl"), [
            #"{"type":"session_meta","payload":{"id":"other","cwd":"\#(other.path)","source":"cli"}}"#
        ])
        try write(codex.appendingPathComponent("session_index.jsonl"), [
            #"{"id":"indexed","thread_name":"Old name"}"#,
            #"{"id":"indexed","thread_name":"Build the agent bar"}"#
        ])

        let copilot = home.appendingPathComponent(".copilot/session-state", isDirectory: true)
        try writeCopilot(copilot.appendingPathComponent("named"), [
            "id: named",
            "cwd: '\(path)'",
            "name: \"Ship the \\\"usage\\\" bar\"",
            "summary: |-",
            "  Long summary",
            "  on two lines"
        ], events: [])
        try writeCopilot(copilot.appendingPathComponent("summarized"), [
            "cwd: \(path)",
            "summary: |-",
            "  Add Copilot",
            "  support"
        ], events: [])
        try writeCopilot(copilot.appendingPathComponent("prompted"), ["cwd: \(path)"], events: [
            #"{"type":"session.start","data":{"sessionId":"prompted","context":{"cwd":"\#(path)"}}}"#,
            #"{"type":"user.message","data":{"content":"Fix the\nterminal resize"}}"#
        ])
        try writeCopilot(copilot.appendingPathComponent("blank"), ["cwd: \(path)"], events: [
            #"{"type":"session.start","data":{"sessionId":"blank"}}"#
        ])
        try FileManager.default.createDirectory(at: copilot.appendingPathComponent("windows"), withIntermediateDirectories: true)
        try "cwd: \(path)  # worktree\r\nsummary: Windows line endings # generated\r\nrepository:\r\n- url: https://example.com\r\n"
            .write(to: copilot.appendingPathComponent("windows/workspace.yaml"), atomically: true, encoding: .utf8)
        try writeCopilot(copilot.appendingPathComponent("elsewhere"), ["cwd: \(other.path)", "summary: Elsewhere"], events: [])

        let openCode = home.appendingPathComponent(".local/share/opencode", isDirectory: true)
        try FileManager.default.createDirectory(at: openCode, withIntermediateDirectories: true)
        try sqlite(openCode.appendingPathComponent("opencode.db"), """
            CREATE TABLE session (id TEXT PRIMARY KEY, parent_id TEXT, directory TEXT NOT NULL, title TEXT NOT NULL,
                                  time_created INTEGER NOT NULL, time_updated INTEGER NOT NULL, time_archived INTEGER);
            INSERT INTO session VALUES ('ses_root', NULL, '\(path)', 'Polish the inspector', 1, 1798000000000, NULL);
            INSERT INTO session VALUES ('ses_child', 'ses_root', '\(path)', 'Subagent task', 1, 1798000000000, NULL);
            INSERT INTO session VALUES ('ses_archived', NULL, '\(path)', 'Archived', 1, 1798000000000, 1798000000001);
            INSERT INTO session VALUES ('ses_other', NULL, '\(other.path)', 'Elsewhere', 1, 1798000000000, NULL);
            INSERT INTO session VALUES ('--dangerously-skip-permissions', NULL, '\(path)', 'Injected flag', 1, 1797500000000, NULL);
            INSERT INTO session VALUES ('ses_accent', NULL, '\(accented.path.uppercased())', 'Accented', 1, 1798000000000, NULL);
            CREATE TABLE session_v2 (id TEXT PRIMARY KEY, directory TEXT NOT NULL, time_updated INTEGER NOT NULL);
            INSERT INTO session_v2 VALUES ('ses_v2', '\(path)', 1797000000000);
            """)

        let index = ConversationIndex(home: home, environment: [:])
        let conversations = await index.conversations(at: path)
        let titles = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0.title) })
        try require(titles == [
            "claude:titled": "Login bug fix",
            "claude:untitled": "Write the tests",
            "claude:renamed-after-ai": "My settings",
            "claude:renamed-twice": "Second name",
            "codex:thread": "Refactor the sidebar",
            "codex:indexed": "Build the agent bar",
            "copilot:named": "Ship the \"usage\" bar",
            "copilot:summarized": "Add Copilot support",
            "copilot:prompted": "Fix the terminal resize",
            "copilot:blank": "Copilot Conversation",
            "copilot:windows": "Windows line endings",
            "opencode:ses_root": "Polish the inspector",
            "opencode:--dangerously-skip-permissions": "Injected flag",
            "opencode:ses_v2": "OpenCode Conversation"
        ], "Conversations are filtered by cwd and titled, got \(titles)")
        try require(await index.conversations(at: path.uppercased()).count == 14, "Paths match on case-insensitive volumes")
        try require(conversations.map(\.updatedAt) == conversations.map(\.updatedAt).sorted(by: >), "Most recent conversations come first")
        try require(["0b8e1c2a-4f6d-4d1e-9a3b-7c5d2e1f0a9b", "ses_root", "rollout.v2"].allSatisfy(AgentConversation.isValidSessionID)
                    && !["--dangerously-skip-permissions", "-r", "", "a b", "a/b", "é"].contains(where: AgentConversation.isValidSessionID),
                    "Session identifiers that could be parsed as options are rejected")
        let injected = conversations.first { $0.sessionID == "--dangerously-skip-permissions" }
        try require(injected?.canResume == false && injected?.resumeCommand == nil, "A conversation with an option-like identifier is listed but cannot be resumed")
        try require(conversations.first { $0.id == "claude:titled" }?.resumeCommand == ["claude", "--resume", "titled"], "Claude resume command")
        try require(conversations.first { $0.id == "codex:thread" }?.resumeCommand == ["codex", "resume", "thread"], "Codex resume command")
        try require(conversations.first { $0.id == "copilot:named" }?.resumeCommand == ["copilot", "--resume", "named"], "Copilot resume command")
        try require(conversations.first { $0.id == "opencode:ses_root" }?.resumeCommand == ["opencode", "--session", "ses_root"], "OpenCode resume command")
        try require(conversations.first { $0.id == "opencode:ses_root" }?.updatedAt == Date(timeIntervalSince1970: 1_798_000_000), "OpenCode times are in milliseconds")

        try write(claude.appendingPathComponent("untitled.jsonl"), [
            #"{"type":"user","cwd":"\#(path)","message":{"role":"user","content":"Write the tests"}}"#,
            #"{"type":"custom-title","customTitle":"Renamed session"}"#
        ])
        let renamed = await index.conversations(at: path)
        try require(renamed.first { $0.id == "claude:untitled" }?.title == "Renamed session", "A changed transcript is read again")
        try append(#"{"type":"custom-title","customTitle":"Third name"}"#, to: claude.appendingPathComponent("renamed-twice.jsonl"))
        let appended = await index.conversations(at: path)
        try require(appended.first { $0.id == "claude:renamed-twice" }?.title == "Third name", "A rename appended to a read transcript is picked up")
        let long = claude.appendingPathComponent("long.jsonl")
        let filler = String(repeating: #"{"type":"assistant","message":{"content":"\#(String(repeating: "x", count: 1_000))"}}"# + "\n", count: 3_000)
        try (#"{"type":"user","cwd":"\#(path)","message":{"role":"user","content":"Long session"}}"# + "\n"
             + #"{"type":"ai-title","aiTitle":"Early title"}"# + "\n" + filler
             + #"{"type":"custom-title","customTitle":"Renamed at the end"}"# + "\n").write(to: long, atomically: true, encoding: .utf8)
        try require(ClaudeTranscript.read(long).title == "Renamed at the end", "The last title of a long transcript is read from its tail")
        try require(ClaudeTranscript.read(long).firstPrompt == "Long session", "The first prompt of a long transcript is read from its head")
        let elsewhere = await index.conversations(at: other.path).map(\.id).sorted()
        try require(elsewhere == ["codex:other", "copilot:elsewhere", "opencode:ses_other"], "Encoded directory alone does not match another cwd, got \(elsewhere)")
        try require(await index.conversations(at: accented.path).map(\.id) == ["opencode:ses_accent"], "OpenCode paths match case-insensitively beyond ASCII")
        try sqlite(openCode.appendingPathComponent("opencode.db"), """
            INSERT INTO session VALUES ('ses_new', NULL, '\(path)', 'Fresh session', 1, 1799000000000, NULL);
            """)
        try require(await index.conversations(at: path).first?.id == "opencode:ses_new", "A changed OpenCode database is read again")
        try testTitlesBetweenHeadAndTail(in: claude, path: path)
        try await testRunningRecheck(home: home, path: path)
        try await testFreshLoadStartsItsOwnCheck(home: home, path: path)
        print("PASS conversation index")
        try await testEnvironmentIndex(root: home.appendingPathComponent("environment", isDirectory: true))
    }

    private static func testEnvironmentIndex(root: URL) async throws {
        let home = root.appendingPathComponent("home", isDirectory: true)
        let worktree = home.appendingPathComponent("Developer/repo", isDirectory: true)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        let homes = AgentHomes.environment(hostHome: home, pathMap: EnvironmentPathMap(hostHome: home.path))
        let guestPath = "/home/heka/Developer/repo"
        let claude = home.appendingPathComponent(".claude/projects/-home-heka-Developer-repo", isDirectory: true)
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try write(claude.appendingPathComponent("guest.jsonl"), [
            #"{"type":"user","cwd":"\#(guestPath)","message":{"role":"user","content":"Fix the build in the container"}}"#
        ])
        let codex = home.appendingPathComponent(".codex/sessions/2026/12/05", isDirectory: true)
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try write(codex.appendingPathComponent("rollout-1-guest.jsonl"), [
            #"{"type":"session_meta","payload":{"id":"guest","cwd":"\#(guestPath)","source":"cli"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"Write the guest tests"}]}}"#
        ])
        try write(codex.appendingPathComponent("rollout-2-host.jsonl"), [
            #"{"type":"session_meta","payload":{"id":"host","cwd":"\#(worktree.path)","source":"cli"}}"#
        ])
        let index = ConversationIndex(homes: homes, listRunningSessions: { path in path == worktree.path ? ["guest"] : [] })
        try require(index.watchedDirectories.first == home.path + "/.claude/projects", "An environment index watches the environment's journals")
        let found = await index.load(at: worktree.path, fresh: true)
        try require(Set(found.map(\.id)) == ["claude:guest", "codex:guest"],
                    "An environment's conversations are found by the container path of the worktree, not its path on the Mac")
        try require(found.first { $0.id == "claude:guest" }?.title == "Fix the build in the container"
                    && found.first { $0.id == "claude:guest" }?.isRunning == true, "Running guest sessions are reported for the worktree on the Mac")
        let mac = ConversationIndex(home: home, environment: [:])
        try require(await mac.conversations(at: worktree.path).map(\.id) == ["codex:host"], "This Mac's index keeps comparing paths on the Mac")
        print("PASS environment conversation index")
    }

    private static func testTitlesBetweenHeadAndTail(in claude: URL, path: String) throws {
        let filler = String(repeating: #"{"type":"assistant","message":{"content":"\#(String(repeating: "x", count: 100))"}}"# + "\n", count: 100)
        let prompt = #"{"type":"user","cwd":"\#(path)","message":{"role":"user","content":"Middle session"}}"# + "\n"
        let renamed = claude.appendingPathComponent("renamed-middle.jsonl")
        try (prompt + filler + #"{"type":"custom-title","customTitle":"Renamed in the middle"}"# + "\n" + filler
             + #"{"type":"ai-title","aiTitle":"Generated later"}"# + "\n" + filler).write(to: renamed, atomically: true, encoding: .utf8)
        try require(ClaudeTranscript.read(renamed, tailLength: 4_096).title == "Renamed in the middle",
                    "A custom title between the head and the tail is read on a cold read and wins over a later AI title")
        let generated = claude.appendingPathComponent("generated-middle.jsonl")
        try (prompt + filler + #"{"type":"ai-title","aiTitle":"Generated in the middle"}"# + "\n" + filler)
            .write(to: generated, atomically: true, encoding: .utf8)
        try require(ClaudeTranscript.read(generated, tailLength: 4_096).title == "Generated in the middle",
                    "An AI title between the head and the tail replaces the first prompt on a cold read")
    }

    private static func testRunningRecheck(home: URL, path: String) async throws {
        let checks = RunningChecks([["titled"], [], []])
        let index = ConversationIndex(home: home, environment: [:], runningTimes: .init(recheckDelay: .milliseconds(200), maximumAge: .seconds(60)),
                                      listRunningSessions: { _ in await checks.next() })
        try require(await index.load(at: path, fresh: false).first { $0.id == "claude:titled" }?.isRunning == true, "A running session is shown as open")
        try await Task.sleep(for: .milliseconds(300))
        try require(await index.load(at: path, fresh: false).first { $0.id == "claude:titled" }?.isRunning == false,
                    "A session that ended without touching its journal is re-checked after the short delay")
        try await Task.sleep(for: .milliseconds(300))
        _ = await index.load(at: path, fresh: false)
        try require(await checks.count == 2, "An idle folder with no running session and unchanged journals keeps its check")
    }

    private static func testFreshLoadStartsItsOwnCheck(home: URL, path: String) async throws {
        let checks = RunningChecks([["titled"], []], delays: [.milliseconds(400), .zero])
        let index = ConversationIndex(home: home, environment: [:], listRunningSessions: { _ in await checks.next() })
        let older = Task { await index.load(at: path, fresh: false) }
        try await Task.sleep(for: .milliseconds(100))
        let fresh = await index.load(at: path, fresh: true)
        try require(fresh.first { $0.id == "claude:titled" }?.isRunning == false, "A fresh load does not join an older in-flight check")
        _ = await older.value
        try require(await index.load(at: path, fresh: false).first { $0.id == "claude:titled" }?.isRunning == false,
                    "An older check finishing late does not replace a newer result")
        try require(await checks.count == 2, "The fresh load ran its own check")
    }

    private actor RunningChecks {
        private let results: [Set<String>]
        private let delays: [Duration]
        private(set) var count = 0

        init(_ results: [Set<String>], delays: [Duration] = []) {
            self.results = results
            self.delays = delays
        }

        func next() async -> Set<String>? {
            let index = count
            count += 1
            if index < delays.count { try? await Task.sleep(for: delays[index]) }
            return index < results.count ? results[index] : results.last
        }
    }

    private static func writeCopilot(_ directory: URL, _ workspace: [String], events: [String]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(directory.appendingPathComponent("workspace.yaml"), workspace)
        if !events.isEmpty { try write(directory.appendingPathComponent("events.jsonl"), events) }
    }

    private static func sqlite(_ database: URL, _ script: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [database.path, script]
        try process.run()
        process.waitUntilExit()
        try require(process.terminationStatus == 0, "sqlite3 fixture")
    }

    private static func append(_ line: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((line + "\n").utf8))
    }

    private static func write(_ url: URL, _ lines: [String], partialLastLine: Bool = false) throws {
        let text = lines.joined(separator: "\n") + (partialLastLine ? "" : "\n")
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

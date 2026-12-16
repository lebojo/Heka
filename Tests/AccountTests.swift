import Foundation

enum AccountTests {
    private actor Queries {
        private(set) var values: [String] = []
        func record(_ provider: UsageProvider, _ directory: String?) { values.append(provider.rawValue + ":" + (directory ?? "default")) }
    }

    private actor Flag {
        var value = false
        func set() { value = true }
    }

    @MainActor static func run() async throws {
        let require = CoreTests.require
        let directory = "/Users/me/Library/Application Support/Heka/Accounts/claude/work-1234abcd"

        try require(ConversationAgent.claude.command(["claude", "--x"], inAccount: directory) == ["/usr/bin/env", "CLAUDE_CONFIG_DIR=\(directory)", "claude", "--x"],
                    "Claude gets CLAUDE_CONFIG_DIR")
        try require(ConversationAgent.codex.command(["codex"], inAccount: directory) == ["/usr/bin/env", "CODEX_HOME=\(directory)", "codex"], "Codex gets CODEX_HOME")
        try require(ConversationAgent.copilot.command(["copilot"], inAccount: directory) == ["copilot"], "Copilot has a single account")
        try require(ConversationAgent.openCode.command(["opencode"], inAccount: directory) == ["opencode"], "OpenCode has a single account")
        try require(ConversationAgent.claude.command(["claude"], inAccount: nil) == ["claude"], "The default account adds nothing")
        try require(ConversationAgent.claude.command(["claude"], inAccount: "relative") == ["claude"]
                        && ConversationAgent.claude.command(["claude"], inAccount: "/x\n; rm -rf ~") == ["claude"], "An unusable account folder is never injected")
        try require(ConversationAgent.claude.accountEnvironment(directory) == ["CLAUDE_CONFIG_DIR": directory] && ConversationAgent.openCode.accountEnvironment(directory).isEmpty,
                    "Account environment per agent")
        try require(ConversationAgent.copilot.accountsUnavailableReason != nil && ConversationAgent.openCode.accountsUnavailableReason != nil
                        && ConversationAgent.claude.accountsUnavailableReason == nil, "Agents without accounts explain why")
        try require(ConversationAgent.launched(by: ["claude", "-x"]) == .claude && ConversationAgent.launched(by: ["/opt/bin/codex"]) == .codex
                        && ConversationAgent.launched(by: ["/usr/bin/env", "CLAUDE_CONFIG_DIR=/x", "claude"]) == nil && ConversationAgent.launched(by: []) == nil,
                    "Only a bare agent command receives the active account")
        let quoted = ["/usr/bin/env", "CLAUDE_CONFIG_DIR=\(directory)", "claude"].map(TerminalAttachScript.shellQuoted).joined(separator: " ")
        try require(quoted == "/usr/bin/env 'CLAUDE_CONFIG_DIR=\(directory)' claude", "A folder with spaces is quoted when typed in a shell")
        try require(ConversationAgent.resumes(["claude", "--resume", "s"]) && ConversationAgent.resumes(["codex", "resume", "s"]) && !ConversationAgent.resumes(["claude", "-x"]),
                    "A resumed session keeps the account it lives in, not the active one")
        print("PASS account variable injection")

        let resume = AgentResume(agent: .claude, sessionID: "abc", skipsPermissions: true, accountDirectory: directory)
        try require(resume.command == ["/usr/bin/env", "CLAUDE_CONFIG_DIR=\(directory)", "claude", "--resume", "abc", "--dangerously-skip-permissions"],
                    "Resuming uses the account the conversation was recorded under")
        try require(resume.inTerminal.accountDirectory == directory, "Continuing in a terminal keeps the account")
        let decoded = try JSONDecoder().decode(AgentResume.self, from: JSONEncoder().encode(resume))
        try require(decoded == resume, "The recorded account survives persistence")
        let legacy = try JSONDecoder().decode(AgentResume.self, from: Data(#"{"agent":"codex","sessionID":"t1"}"#.utf8))
        try require(legacy.accountDirectory == nil && legacy.command == ["codex", "resume", "t1"], "A resume recorded before accounts belongs to the default account")
        let process = AgentProcess(agent: .codex, startedAt: .now, directory: "/p", sessionID: "t2", accountDirectory: directory)
        try require(process.resume?.command == ["/usr/bin/env", "CODEX_HOME=\(directory)", "codex", "resume", "t2"], "A running agent records its account")
        let conversation = AgentConversation(agent: .claude, sessionID: "s1", title: "T", updatedAt: .now, accountDirectory: directory)
        try require(conversation.resumeCommand == ["/usr/bin/env", "CLAUDE_CONFIG_DIR=\(directory)", "claude", "--resume", "s1"], "A conversation found in an account resumes in it")
        try require(AgentResume(agent: .claude, sessionID: "--evil", accountDirectory: directory).command == nil, "An unsafe session identifier is still refused")
        print("PASS account selection for resume")

        let existing = [AgentAccount(id: UUID(), agent: .claude, name: "Work", directory: directory)]
        try require((try? AgentAccountRules.validatedName("  Home ", for: .claude, among: existing)) == "Home", "Names are trimmed")
        try require((try? AgentAccountRules.validatedName("work", for: .claude, among: existing)) == nil, "Names are unique per agent, ignoring case")
        try require((try? AgentAccountRules.validatedName("Work", for: .codex, among: existing)) == "Work", "Another agent may reuse a name")
        try require((try? AgentAccountRules.validatedName("   ", for: .claude, among: [])) == nil, "An empty name is refused")
        try require((try? AgentAccountRules.validatedName(String(repeating: "x", count: 41), for: .claude, among: [])) == nil, "A long name is refused")
        try require((try? AgentAccountRules.validatedName("a\nb", for: .claude, among: [])) == nil, "A multi-line name is refused")
        let id = UUID(uuidString: "12345678-AAAA-BBBB-CCCC-DDDDDDDDDDDD")!
        try require(AgentAccountRules.folderName(for: "Work / Été!", id: id) == "work-t-12345678", "Folder names are ASCII slugs with the identifier")
        try require(AgentAccountRules.folderName(for: "///", id: id) == "account-12345678", "A name without letters still gets a folder name")
        let root = URL(fileURLWithPath: "/tmp/heka-accounts-root")
        try require(AgentAccountRules.isInside("/tmp/heka-accounts-root/claude/x", root: root) && !AgentAccountRules.isInside("/tmp/heka-accounts-root/../etc", root: root)
                        && !AgentAccountRules.isInside("/tmp/heka-accounts-root", root: root) && !AgentAccountRules.isInside("/tmp/heka-accounts-rootx/y", root: root),
                    "Only folders inside Heka’s account folder are ever touched")
        print("PASS account naming and validation")

        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("heka-accounts-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let accountsRoot = base.appendingPathComponent("Accounts", isDirectory: true)
        let fresh = AgentAccountStore(root: accountsRoot)
        try require(fresh.accounts.isEmpty && fresh.loadNotice == nil && fresh.active(for: .claude) == nil && fresh.activeDirectory(for: .codex) == nil,
                    "No accounts file means the default account only")
        let work = try fresh.create(name: "Work", for: .claude)
        let permissions = (try FileManager.default.attributesOfItem(atPath: work.directory)[.posixPermissions] as? NSNumber)?.intValue
        try require(permissions == 0o700 && AgentAccountRules.isInside(work.directory, root: accountsRoot), "The account folder is private and inside Heka’s folder")
        try require((try? fresh.create(name: "work", for: .claude)) == nil, "A duplicate account is refused")
        try require((try? fresh.create(name: "Any", for: .copilot)) == nil, "An agent without accounts refuses one")
        try fresh.setActive(work, for: .claude)
        try require(fresh.activeDirectory(for: .claude) == work.directory && fresh.activeDirectory(for: .codex) == nil, "The active account is per agent")
        let reloaded = AgentAccountStore(root: accountsRoot)
        try require(reloaded.accounts == [work] && reloaded.activeDirectory(for: .claude) == work.directory, "Accounts and the active choice persist")

        try require(reloaded.launchProblem(nil, for: .claude) == nil && reloaded.launchProblem(work.directory, for: .claude) == nil, "A present account folder and the default account launch")
        try require(reloaded.launchProblem("/nowhere", for: .claude)?.contains("removed from Heka") == true, "A session recorded under an unknown account is refused, not moved to another")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: work.directory)
        try require(reloaded.launchProblem(work.directory, for: .claude)?.contains("can’t read and write") == true, "An unwritable account folder is a precise problem")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: work.directory)
        let hidden = work.directory + "-gone"
        try FileManager.default.moveItem(atPath: work.directory, toPath: hidden)
        try require(reloaded.launchProblem(work.directory, for: .claude)?.contains("can’t bill another account") == true, "A deleted account folder is never replaced by another account")
        try FileManager.default.moveItem(atPath: hidden, toPath: work.directory)
        try require(reloaded.name(ofDirectory: work.directory, for: .claude) == "Work" && reloaded.name(ofDirectory: nil, for: .claude) == nil, "A running agent’s account is named")

        var inUse = true
        var trashed: [URL] = []
        let removable = AgentAccountStore(root: accountsRoot, trash: { trashed.append($0) })
        removable.isInUse = { _ in inUse }
        try require((try? removable.remove(work)) == nil && removable.accounts == [work] && trashed.isEmpty, "An account used by a terminal cannot be removed")
        inUse = false
        var changedAgents: [ConversationAgent] = []
        removable.changed = { changedAgents.append($0) }
        try removable.remove(work)
        try require(trashed == [URL(fileURLWithPath: work.directory, isDirectory: true)] && removable.accounts.isEmpty && removable.activeDirectory(for: .claude) == nil
                        && changedAgents == [.claude] && AgentAccountStore(root: accountsRoot).accounts.isEmpty,
                    "Removing moves the folder to the Trash and falls back to the default account")
        let stranger = AgentAccount(id: UUID(), agent: .claude, name: "Stranger", directory: "/Users/me/.claude")
        try require((try? removable.remove(stranger)) == nil && trashed.count == 1, "A folder outside Heka’s account folder is never trashed")

        try Data("{ not json".utf8).write(to: accountsRoot.appendingPathComponent("accounts.json"))
        let corrupt = AgentAccountStore(root: accountsRoot)
        try require(corrupt.accounts.isEmpty && corrupt.loadNotice != nil && FileManager.default.fileExists(atPath: accountsRoot.appendingPathComponent("accounts.json.invalid").path),
                    "A corrupt file is kept aside and explained")
        let escaping = AgentAccountFile(accounts: [AgentAccount(id: UUID(), agent: .codex, name: "Out", directory: "/Users/me/.codex")])
        try JSONEncoder().encode(escaping).write(to: accountsRoot.appendingPathComponent("accounts.json"))
        let escaped = AgentAccountStore(root: accountsRoot)
        try require(escaped.accounts.isEmpty && escaped.loadNotice != nil, "An account pointing outside Heka’s folder is ignored with a notice")
        print("PASS account store and migration")

        let signedIn = Flag()
        let watching = AgentAccountStore(root: accountsRoot, isSignedIn: { _ in await signedIn.value })
        let codex = try watching.create(name: "Pro", for: .codex)
        watching.watchSignIn(codex, interval: .milliseconds(10), timeout: .seconds(5))
        try require(watching.signIns[codex.id] == .waiting, "Sign-in is awaited")
        await signedIn.set()
        try await eventually("sign-in is detected") { watching.signIns[codex.id] == .signedIn }
        let neverSigned = AgentAccountStore(root: accountsRoot, isSignedIn: { _ in false })
        neverSigned.watchSignIn(codex, interval: .milliseconds(5), timeout: .milliseconds(40))
        try await eventually("sign-in times out") { if case .failed(let message)? = neverSigned.signIns[codex.id] { message.contains("CODEX_HOME") } else { false } }
        print("PASS account sign-in detection")

        let queries = Queries()
        let store = AgentAccountStore(root: base.appendingPathComponent("UsageAccounts", isDirectory: true))
        let alternate = try store.create(name: "Alt", for: .claude)
        let usage = UsageStore(providers: [.claude, .codex], query: { provider in
            await queries.record(provider, nil)
            return ProviderUsage(provider: provider, plan: "Default", windows: [UsageWindow(kind: .weekly, usedPercent: 100, resetsAt: nil)], spend: nil, updatedAt: .now)
        }, accountQuery: { provider, directory in
            await queries.record(provider, directory)
            return ProviderUsage(provider: provider, plan: "Alt", windows: [UsageWindow(kind: .weekly, usedPercent: 20, resetsAt: nil)], spend: nil, updatedAt: .now)
        })
        usage.accounts = store
        await usage.refresh()
        let first = await queries.values
        try require(first.sorted() == ["claude:default", "codex:default"], "Usage uses the default account until another is active")
        await usage.refreshAccounts(of: .claude)
        let second = await queries.values
        try require(second.count == 3 && second.last == "claude:" + alternate.directory, "The sheet fetches the other accounts, lazily")
        await usage.refreshAccounts(of: .claude)
        let third = await queries.values
        try require(third.count == 3, "Other accounts follow the 5-minute policy")
        try require(usage.accountState(of: .claude, directory: alternate.directory).usage?.plan == "Alt"
                        && usage.directoriesWithRoom(for: .claude) == [alternate.directory], "A full limit points at the account that still has room")
        try store.setActive(alternate, for: .claude)
        await usage.activeAccountChanged(.claude)
        try require(usage.state(for: .claude).usage?.plan == "Alt" && usage.directoriesWithRoom(for: .claude).isEmpty, "The bar follows the active account")
        let fourth = await queries.values
        try require(fourth.last == "claude:" + alternate.directory, "Switching fetches the new account at once")
        print("PASS account usage")

        try await benchmarkIndex(in: base)
    }

    private static func benchmarkIndex(in base: URL) async throws {
        let home = base.appendingPathComponent("home", isDirectory: true)
        let project = home.appendingPathComponent("Project", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        func journal(in config: URL, session: String) throws {
            let folder = config.appendingPathComponent("projects/\(ClaudeTranscript.directoryName(for: project.path))", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let line = #"{"type":"user","cwd":"\#(project.path)","message":{"role":"user","content":"Task \#(session)"}}"# + "\n"
            try line.write(to: folder.appendingPathComponent(session + ".jsonl"), atomically: true, encoding: .utf8)
        }
        for number in 0..<40 { try journal(in: home.appendingPathComponent(".claude"), session: "default-\(number)") }
        let index = ConversationIndex(home: home, environment: [:])
        let clock = ContinuousClock()
        let alone = await clock.measure { _ = await index.conversations(at: project.path) }
        let defaults = await index.conversations(at: project.path)
        try require(defaults.count == 40 && defaults.allSatisfy { $0.accountDirectory == nil }, "Without accounts the index lists the default account only")

        var accounts: [AgentAccount] = []
        for number in 0..<5 {
            let directory = base.appendingPathComponent("Accounts/claude/extra-\(number)", isDirectory: true)
            accounts.append(AgentAccount(id: UUID(), agent: .claude, name: "Extra \(number)", directory: directory.path))
            for session in 0..<40 { try journal(in: directory, session: "extra-\(number)-\(session)") }
        }
        await index.setAccounts(accounts)
        let cold = await clock.measure { _ = await index.conversations(at: project.path) }
        let warm = await clock.measure { _ = await index.conversations(at: project.path) }
        let all = await index.conversations(at: project.path)
        try require(all.count == 240 && Set(all.compactMap(\.accountDirectory)) == Set(accounts.map(\.directory)), "Conversations of every account are found, tagged with their account")
        try require(all.first { $0.sessionID == "extra-3-7" }?.resumeCommand?.contains("CLAUDE_CONFIG_DIR=\(accounts[3].directory)") == true, "A conversation of an account resumes in it")
        try require(index.watchedDirectories.count == 9, "Each account folder is watched")
        try require(warm < .seconds(1), "Five accounts stay fast once cached")
        await index.setAccounts([])
        let back = await index.conversations(at: project.path)
        try require(back.count == 40, "Removing the accounts stops scanning them")
        print("PASS account conversation index (default only, 40 sessions: \(alone); 5 accounts, 240 sessions: cold \(cold), warm \(warm))")
    }

    @MainActor private static func eventually(_ message: String, _ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError(message: "Timed out: " + message)
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        try CoreTests.require(condition, message)
    }
}

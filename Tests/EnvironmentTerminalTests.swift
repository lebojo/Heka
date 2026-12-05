import Foundation
import os
import SQLite3

private final class Recorder<Value: Sendable>: Sendable {
    private let values = OSAllocatedUnfairLock<[Value]>(initialState: [])
    func append(_ value: Value) { values.withLock { $0.append(value) } }
    var all: [Value] { values.withLock { $0 } }
}

enum EnvironmentTerminalTests {
    private static let terminalID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private static let projectID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000001")!
    private static let worktreeID = UUID(uuidString: "AAAAAAAA-0000-0000-0000-000000000002")!
    private static let rolloutName = "rollout-2026-12-05T10-00-00-0199a213-81c0-7800-8aa1-bbab2a035a53.jsonl"

    static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    static func run(in root: URL) async throws {
        try launchArguments()
        try attachScripts(in: root.appendingPathComponent("attach", isDirectory: true))
        try parser()
        try agentDetection(in: root.appendingPathComponent("agents", isDirectory: true))
        try await confinement(in: root.appendingPathComponent("confinement", isDirectory: true))
        try await guestFiles(in: root.appendingPathComponent("guest-files", isDirectory: true))
        try homes()
        try signals()
        try await probeScript(in: root.appendingPathComponent("probe", isDirectory: true))
        try await probeRegistry()
        try await probeStoppedBeforeStart()
    }

    private static func spec() -> ContainerSpec {
        var spec = ContainerSpec(image: ContainerSpec.defaultImage, containerName: "heka-env-1234abcd")
        spec.variables = ["EDITOR": "vim", "HEKA_TERMINAL_ID": "spoofed", "HOME": "/root", "PATH": "/custom/bin", "bad name": "x"]
        return spec
    }

    private static func launchArguments() throws {
        let hostHome = "/Users/me/Library/Application Support/Heka/Environments/E/home"
        let map = EnvironmentPathMap(hostHome: hostHome)
        let terminal = ContainerLaunch.Terminal(hostDirectory: hostHome + "/Developer/repo", terminalID: terminalID,
                                                projectID: projectID, worktreeID: worktreeID)
        let exec = try ContainerLaunch.exec(terminal, spec: spec(), pathMap: map)
        let arguments = try ContainerArguments.exec(exec)
        try require(Array(arguments.prefix(7)) == ["exec", "-i", "-t", "-u", "heka", "-w", "/home/heka/Developer/repo"],
                    "A container terminal runs interactively with a TTY, as heka, in the container path of its worktree")
        try require(Array(arguments.suffix(3)) == ["heka-env-1234abcd", "/bin/bash", "-l"], "A plain container terminal starts the environment's login shell")
        let variables = stride(from: 0, to: arguments.count - 1, by: 1).compactMap { arguments[$0] == "-e" ? arguments[$0 + 1] : nil }
        try require(variables == [
            "HOME=/home/heka", "USER=heka", "LOGNAME=heka", "SHELL=/bin/bash", "TERM=xterm-256color", "COLORTERM=truecolor", "TERM_PROGRAM=Heka",
            "LANG=C.UTF-8", "HEKA_PROJECT_ID=\(projectID.uuidString)", "HEKA_WORKTREE_ID=\(worktreeID.uuidString)",
            "HEKA_TERMINAL_ID=\(terminalID.uuidString)", "HEKA_LAUNCH_ID=\(terminal.launchID.uuidString)", "HEKA_INSTANCE=/opt/heka",
            "HEKA_CLI=/opt/heka/bin/heka", "EDITOR=vim", "PATH=/custom/bin"
        ], "Container terminals get the guest's variables, the environment's own ones, and never a reserved or invalid one")
        let macPath = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin"
        try require(!variables.contains { $0.contains(macPath) } && !variables.contains { $0.hasPrefix("HEKA_INSTANCE=/Users") },
                    "The Mac's PATH and heka instance never reach the container")
        let plain = try ContainerLaunch.exec(terminal, spec: ContainerSpec(environmentID: UUID()), pathMap: map)
        try require(plain.environment.last == ContainerExec.Variable(name: "PATH", value: ContainerLaunch.searchPath)
                    && ContainerLaunch.searchPath.hasPrefix("/opt/heka/bin:/home/heka/.local/bin:"),
                    "The guest PATH starts with the heka client and the environment's tools")

        try require(ContainerLaunch.guestCommand(running: ["claude", "--resume", "x"], keepingShell: true, shell: "/bin/bash")
                    == ["/bin/bash", "-l", "-i", "-c", "trap : INT; \"$@\"; exec \"$0\" -l", "/bin/bash", "claude", "--resume", "x"],
                    "A resumed command runs in the guest's login shell, which stays open afterwards")
        try require(ContainerLaunch.guestCommand(running: ["codex"], keepingShell: false, shell: "/bin/zsh")
                    == ["/bin/zsh", "-l", "-i", "-c", "exec \"$@\"", "heka", "codex"], "A command replaces the guest shell")
        try require(ContainerLaunch.guestCommand(running: ["claude"], keepingShell: true, shell: "/usr/bin/fish")
                    == ["/bin/sh", "-l", "-i", "-c", "trap : INT; \"$@\"; exec \"$0\" -l", "/usr/bin/fish", "claude"],
                    "A non-POSIX guest shell runs commands through the guest's /bin/sh, never the Mac's zsh")
        try require(ContainerLaunch.guestCommand(running: [], keepingShell: false, shell: "/usr/bin/fish") == ["/usr/bin/fish", "-l"],
                    "A non-POSIX guest shell opens as a login shell")

        let floating = ContainerLaunch.Terminal(hostDirectory: "/elsewhere", terminalID: terminalID)
        let floatingExec = try ContainerLaunch.exec(floating, spec: spec(), pathMap: map)
        try require(floatingExec.workingDirectory == "/home/heka" && floating.marker.key == "HEKA_FLOATING_ID"
                    && !floatingExec.environment.contains { $0.name == "HEKA_TERMINAL_ID" || $0.name == "HEKA_PROJECT_ID" },
                    "A floating terminal outside the environment opens in the guest home and is marked without a workspace terminal")
        let keepShell = ContainerLaunch.Terminal(hostDirectory: hostHome, command: ["claude", "--resume", "x"], keepsShell: true, terminalID: terminalID,
                                                 projectID: projectID, worktreeID: worktreeID)
        let resumed = try ContainerArguments.exec(ContainerLaunch.exec(keepShell, spec: ContainerSpec(environmentID: UUID()), pathMap: map))
        try require(resumed.contains("-w") && resumed[resumed.firstIndex(of: "-w")! + 1] == "/home/heka" && resumed.last == "x"
                    && LoginShell.hasLeftCommand(Array(resumed.suffix(9))) == false,
                    "A restored container terminal resumes its agent, and still runs the command until it ends")
        let host = ContainerLaunch.hostEnvironment(inheriting: ["PATH": "/bin", "HEKA_TERMINAL_ID": "x", "CLAUDECODE": "1"])
        try require(host["PATH"] == "/bin" && host["HEKA_TERMINAL_ID"] == nil && host["TERM"] == "xterm-256color",
                    "The container CLI process runs with the Mac's environment, without terminal session variables")
        print("PASS container terminal launch")
    }

    private static func attachScripts(in root: URL) throws {
        let home = root.appendingPathComponent("home", isDirectory: true)
        let location = TerminalAttachScript.Location.environment(hostHome: home)
        let made = try TerminalAttachScript.make(command: ["opencode", "attach", "http://127.0.0.1:4096"], environment: ["OPENCODE_PASSWORD": "it's"],
                                                 in: location)
        guard let script = made.script else { throw WorkspaceError(message: "FAIL: attach script") }
        let name = script.lastPathComponent
        try require(script.deletingLastPathComponent().standardizedFileURL.path == home.appendingPathComponent(".cache/heka").standardizedFileURL.path
                    && name.hasPrefix("attach-") && name.hasSuffix(".sh"), "The attach script of a container terminal is written in the environment's cache")
        try require(made.line == " /bin/sh /home/heka/.cache/heka/\(name)", "The guest runs the attach script by its container path")
        let attributes = try FileManager.default.attributesOfItem(atPath: script.path)
        try require((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600, "The attach script is private")
        let body = try String(contentsOf: script, encoding: .utf8)
        try require(body == "rm -f -- /home/heka/.cache/heka/\(name)\nexport OPENCODE_PASSWORD='it'\\''s'\nexec opencode attach http://127.0.0.1:4096\n",
                    "The attach script deletes itself through its container path")
        let hostScript = try TerminalAttachScript.make(command: ["opencode"], environment: ["A": "1"])
        defer { hostScript.script.map { try? FileManager.default.removeItem(at: $0) } }
        try require(hostScript.script?.deletingLastPathComponent().standardizedFileURL == FileManager.default.temporaryDirectory.standardizedFileURL
                    && hostScript.script?.lastPathComponent.hasPrefix("heka-attach-") == true
                    && hostScript.line == " /bin/sh \(hostScript.script!.path)", "This Mac keeps its attach scripts in the temporary folder")
        let direct = try TerminalAttachScript.make(command: ["claude"], environment: [:], in: location)
        try require(direct.line == "claude" && direct.script == nil, "Without variables, the attach command is typed directly")
        let planted = root.appendingPathComponent("planted-home", isDirectory: true)
        let outside = root.appendingPathComponent("planted-outside", isDirectory: true)
        try FileManager.default.createDirectory(at: planted, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: planted.appendingPathComponent(".cache"), withDestinationURL: outside)
        let refused = (try? TerminalAttachScript.make(command: ["opencode"], environment: ["A": "1"], in: .environment(hostHome: planted))) == nil
        let leaked = (try? FileManager.default.contentsOfDirectory(atPath: outside.path)) ?? []
        try require(refused && leaked.isEmpty, "An attach script is never written through a link planted in the environment's cache")
        print("PASS container attach script")
    }

    static let fixture = """
    noise before the first snapshot
    #HEKA-PROBE BEGIN 7 1764900000 100
    P\t1\t0\t1\t-1\t1\t0\tvminitd\t
    P\t40\t1\t40\t77\t500\t34816\tbash\t/home/heka/Developer/repo
    A\t40\t/bin/bash\t-l\t
    E\t40\tHEKA_TERMINAL_ID\t11111111-2222-3333-4444-555555555555
    P\t77\t40\t77\t77\t900\t34816\tclaude\t/home/heka/Developer/repo/sub dir
    A\t77\tnode\t/home/heka/.local/bin/claude\t--resume\tx\\ty\\\\z\\nw\t
    E\t77\tHEKA_TERMINAL_ID\t11111111-2222-3333-4444-555555555555
    P\t78\t77\t77\t77\t905\t34816\tnode\t/home/heka/Developer/repo
    A\t78\tnode\t/home/heka/.npm/mcp-server.js\t
    P\t90\t1\t90\t91\t950\t34817\tbash\t/home/heka
    A\t90\t-bash\t
    E\t90\tHEKA_TERMINAL_ID\t99999999-2222-3333-4444-555555555555
    P\t91\t90\t91\t91\t960\t34817\tcodex\t/home/heka/Developer/other
    A\t91\tcodex\t
    E\t91\tCODEX_HOME\t/home/heka/.codex
    F\t91\t/home/heka/.codex/sessions/2026/12/05/\(rolloutName)
    A\t95\tvanished\t
    #HEKA-PROBE END 7
    #HEKA-PROBE BEGIN 8 1764900000 100
    P\t1\t0\t1\t-1\t1\t0\tvminitd\t
    """

    private static func parser() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var parser = ProcessSnapshotParser()
        let bytes = Array(fixture.utf8)
        var snapshots: [ProcessSnapshot] = []
        for chunk in stride(from: 0, to: bytes.count, by: 37) {
            snapshots += parser.consume(Data(bytes[chunk..<min(chunk + 37, bytes.count)]), at: date)
        }
        try require(snapshots.count == 1, "Only complete snapshots are published, whatever the chunking")
        let snapshot = snapshots[0]
        try require(Set(snapshot.entries.keys) == [1, 40, 77, 78, 90, 91], "A process that vanished during the read is left out")
        let claude = snapshot.entries[77]
        try require(claude?.arguments == ["node", "/home/heka/.local/bin/claude", "--resume", "x\ty\\z\nw"], "Arguments decode tabs, backslashes and newlines")
        try require(claude?.directory == "/home/heka/Developer/repo/sub dir" && claude?.parent == 40 && claude?.group == 77 && claude?.terminalGroup == 77,
                    "Process fields are read from the snapshot")
        try require(snapshot.entries[1]?.directory == nil && snapshot.entries[1]?.arguments.isEmpty == true, "An unreadable directory is absent")
        try require(snapshot.startDate(of: 77) == Date(timeIntervalSince1970: 1_764_900_009), "Start dates come from the boot time and clock ticks")
        try require(snapshot.children(of: 40) == [77] && snapshot.children(of: 77) == [78], "Children are indexed by parent")
        try require(snapshot.root(marked: "HEKA_TERMINAL_ID", value: terminalID.uuidString) == 40,
                    "A terminal's root is the marked process whose parent isn't marked")
        try require(snapshot.root(marked: "HEKA_TERMINAL_ID", value: UUID().uuidString) == nil, "An unknown terminal has no root")
        try require(snapshot.capturedAt == date && snapshot.isFresh(at: date.addingTimeInterval(4)) && !snapshot.isFresh(at: date.addingTimeInterval(6)),
                    "Snapshots expire after a few seconds")
        try require(ProcessSnapshotParser.unescaped("a\\\\b\\tc\\") == "a\\b\tc\\", "Unknown or trailing escapes are kept")
        var restarted = ProcessSnapshotParser()
        let mismatched = "#HEKA-PROBE BEGIN 1 0 100\nP\t5\t1\t5\t5\t1\t0\tsh\t/\n#HEKA-PROBE END 2\n"
        try require(restarted.consume(Data(mismatched.utf8)).isEmpty, "A snapshot whose end doesn't match its beginning is dropped")
        var oversized = ProcessSnapshotParser()
        var published = oversized.consume(Data("#HEKA-PROBE BEGIN 3 0 100\nP\t5\t1\t5\t5\t1\t0\tsh\t/\nA\t5\t".utf8))
        published += oversized.consume(Data(repeating: UInt8(ascii: "x"), count: ProcessSnapshotParser.lineLimit + 1))
        published += oversized.consume(Data("xx\nP\t6\t1\t6\t6\t2\t0\tsh\t/\n#HEKA-PROBE END 3\n".utf8))
        try require(published.count == 1 && Set(published[0].entries.keys) == [5, 6] && published[0].entries[5]?.arguments.isEmpty == true,
                    "An oversized line is skipped without dropping the rest of its snapshot")
        try launchRoots()
        print("PASS container probe parser")
    }

    private static func launchRoots() throws {
        let terminal = terminalID.uuidString
        let current = UUID().uuidString
        let text = """
        #HEKA-PROBE BEGIN 1 0 100
        P\t30\t1\t30\t30\t100\t0\ttmux\t/
        E\t30\tHEKA_TERMINAL_ID\t\(terminal)
        E\t30\tHEKA_LAUNCH_ID\told-launch
        P\t60\t1\t60\t60\t800\t34816\tbash\t/
        E\t60\tHEKA_TERMINAL_ID\t\(terminal)
        E\t60\tHEKA_LAUNCH_ID\t\(current)
        P\t61\t60\t61\t61\t810\t34816\tclaude\t/
        E\t61\tHEKA_TERMINAL_ID\t\(terminal)
        E\t61\tHEKA_LAUNCH_ID\t\(current)
        P\t70\t1\t70\t70\t50\t0\tnohup\t/
        E\t70\tHEKA_TERMINAL_ID\t\(terminal)
        P\t71\t1\t71\t71\t60\t34817\tbash\t/
        E\t71\tHEKA_TERMINAL_ID\t\(terminal)
        P\t72\t1\t72\t72\t40\t34818\tbash\t/
        E\t72\tHEKA_TERMINAL_ID\t\(terminal)
        #HEKA-PROBE END 1
        
        """
        guard let snapshot = ProcessSnapshotParser.parse(text).first else { throw WorkspaceError(message: "FAIL: launch snapshot") }
        try require(snapshot.root(marked: "HEKA_TERMINAL_ID", value: terminal, launch: current) == 60,
                    "A reopened terminal's root is its own launch, not an older process left with the same terminal ID")
        try require(snapshot.root(marked: "HEKA_TERMINAL_ID", value: terminal, launch: UUID().uuidString) == 71,
                    "Without its launch, the newest unlaunched process with a terminal is the root")
        try require(snapshot.root(marked: "HEKA_TERMINAL_ID", value: terminal) == 72, "Without a launch ID, the earliest marked root is kept")
        let marker = ContainerLaunch.Terminal(hostDirectory: "/", terminalID: terminalID, projectID: projectID, worktreeID: worktreeID).marker
        try require(marker.launch != nil && marker.launch != ContainerLaunch.Terminal(hostDirectory: "/", terminalID: terminalID).marker.launch,
                    "Every launch of a terminal carries its own launch ID")
    }

    private static func probeStoppedBeforeStart() async throws {
        let launches = Recorder<Int>()
        let probe = ContainerProcessProbe(launch: {
            launches.append(1)
            throw WorkspaceError(message: "unused")
        }) { _ in }
        await probe.stop()
        await probe.start()
        let running = await probe.isRunning
        try await Task.sleep(for: .milliseconds(100))
        try require(!running && launches.all.isEmpty, "A probe stopped before it started never starts")
        print("PASS container probe stop before start")
    }

    private static func agentDetection(in root: URL) throws {
        let home = root.appendingPathComponent("home", isDirectory: true)
        let map = EnvironmentPathMap(hostHome: home.path)
        let homes = AgentHomes.environment(hostHome: home, pathMap: map)
        guard let snapshot = ProcessSnapshotParser.parse(fixture).first,
              let guest = GuestTerminal(snapshot: snapshot, marker: ContainerLaunch.Marker(key: "HEKA_TERMINAL_ID", value: terminalID.uuidString), pathMap: map),
              let codexRoot = GuestTerminal(snapshot: snapshot, marker: ContainerLaunch.Marker(key: "HEKA_TERMINAL_ID", value: "99999999-2222-3333-4444-555555555555"),
                                            pathMap: map) else { throw WorkspaceError(message: "FAIL: guest terminals") }
        try require(guest.root == 40 && !guest.isRootInForeground && guest.groups == [40, 77] && guest.arguments == ["/bin/bash", "-l"],
                    "The guest terminal knows its shell, foreground group and arguments")
        try require(guest.hostDirectory == home.path + "/Developer/repo", "The guest shell's directory is mapped back to the Mac")

        let sessionID = UUID().uuidString.lowercased()
        let sessions = homes.claudeSessions
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        try #"{"pid":77,"sessionId":"\#(sessionID)","cwd":"/home/heka/Developer/repo","status":"busy"}"#
            .write(to: sessions.appendingPathComponent("77.json"), atomically: true, encoding: .utf8)
        let claude = AgentProcess.find(under: guest.root, fallbackDirectory: "/fallback", homes: homes, table: guest.table)
        try require(claude?.agent == .claude && claude?.pid == 77 && claude?.directory == home.path + "/Developer/repo/sub dir",
                    "Claude is found under the guest terminal, in its directory on the Mac")
        try require(claude?.sessionID == sessionID && claude?.claudeStatus == "busy"
                    && claude?.transcriptPath == home.path + "/.claude/projects/-home-heka-Developer-repo/\(sessionID).jsonl",
                    "Claude's session comes from the environment's .claude, with its transcript under the container path's folder")
        try require(claude?.startedAt == snapshot.startDate(of: 77) && claude?.isRunning(in: guest.table) == true
                    && claude?.processGroup(in: guest.table) == 77, "The guest agent keeps its start date and process group")

        let codex = AgentProcess.find(under: codexRoot.root, fallbackDirectory: "/fallback", homes: homes, table: codexRoot.table)
        try require(codex?.agent == .codex && codex?.sessionID == "0199a213-81c0-7800-8aa1-bbab2a035a53"
                    && codex?.transcriptPath == home.path + "/.codex/sessions/2026/12/05/\(rolloutName)"
                    && codex?.directory == home.path + "/Developer/other", "Codex's open rollout is mapped to the Mac")

        let unmapped = ContainerProcessTable(snapshot: snapshot, pathMap: .unreachable)
        try require(AgentProcess.find(under: 40, fallbackDirectory: "/fallback", homes: homes, table: unmapped)?.directory == "/fallback",
                    "A directory outside the environment falls back to the terminal's folder")

        let database = homes.codexHome.appendingPathComponent("state_5.sqlite")
        let rollout = homes.codexSessions.appendingPathComponent("2026/12/06/rollout-x-\(UUID().uuidString.lowercased()).jsonl")
        try FileManager.default.createDirectory(at: rollout.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: rollout)
        var connection: OpaquePointer?
        try require(sqlite3_open(database.path, &connection) == SQLITE_OK, "Create the Codex state database")
        let guestRollout = "/home/heka/.codex/sessions/2026/12/06/" + rollout.lastPathComponent
        let sql = "CREATE TABLE threads(id TEXT, rollout_path TEXT, cwd TEXT, created_at INTEGER, archived INTEGER);"
            + "INSERT INTO threads VALUES ('thread-1', '\(guestRollout)', '/home/heka/Developer/repo', 1800000000, 0);"
        try require(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK, "Fill the Codex state database")
        sqlite3_close(connection)
        let match = AgentSessionLocator.codex(home: homes.codexHome, directory: "/home/heka/Developer/repo",
                                              startedAt: Date(timeIntervalSince1970: 1_800_000_000), sessionID: nil, pathMap: map)
        try require(match == AgentSessionLocator.Match(id: "thread-1", path: rollout.path), "Codex's recorded rollout path is mapped to the Mac")
        try require(AgentSessionLocator.codex(home: homes.codexHome, directory: "/home/heka/Developer/repo",
                                              startedAt: Date(timeIntervalSince1970: 1_800_000_000), sessionID: nil) == nil,
                    "Without the path map, a container rollout path doesn't exist on the Mac")

        let running = ClaudeSessionFiles.running(in: sessions, cwd: "/home/heka/Developer/repo", snapshot: snapshot, pathMap: map)
        try require(running == [sessionID], "A Claude session is running when its guest process is in the snapshot")
        try require(ClaudeSessionFiles.running(in: sessions, cwd: "/home/heka/Developer/other", snapshot: snapshot, pathMap: map).isEmpty,
                    "Running Claude sessions are matched by their container directory")
        print("PASS agents inside a container")
    }

    private static func confinement(in root: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let base = URL(fileURLWithPath: WorkspacePath.canonical(root), isDirectory: true)
        let home = base.appendingPathComponent("home", isDirectory: true)
        let mac = base.appendingPathComponent("mac", isDirectory: true)
        let sessionID = UUID().uuidString.lowercased()
        let cwd = "/home/heka/Developer/repo"
        func write(_ relative: String, _ text: String) throws {
            let url = mac.appendingPathComponent(relative)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try write(".claude/sessions/77.json", #"{"pid":77,"sessionId":"\#(sessionID)","cwd":"\#(cwd)","status":"busy"}"#)
        try write(".claude/projects/-home-heka-Developer-repo/\(sessionID).jsonl",
                  #"{"type":"user","cwd":"\#(cwd)","message":{"role":"user","content":"Mac secret prompt"}}"# + "\n")
        try write(".codex/sessions/2026/12/05/\(rolloutName)", "")
        try fm.createDirectory(at: home.appendingPathComponent("Developer/repo", isDirectory: true), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent(".claude"), withDestinationURL: mac.appendingPathComponent(".claude"))
        try fm.createSymbolicLink(at: home.appendingPathComponent(".codex"), withDestinationURL: mac.appendingPathComponent(".codex"))

        let map = EnvironmentPathMap(hostHome: home.path)
        let homes = AgentHomes.environment(hostHome: home, pathMap: map)
        guard let snapshot = ProcessSnapshotParser.parse(fixture).first,
              let guest = GuestTerminal(snapshot: snapshot, marker: ContainerLaunch.Marker(key: "HEKA_TERMINAL_ID", value: terminalID.uuidString), pathMap: map),
              let codexRoot = GuestTerminal(snapshot: snapshot, marker: ContainerLaunch.Marker(key: "HEKA_TERMINAL_ID", value: "99999999-2222-3333-4444-555555555555"),
                                            pathMap: map) else { throw WorkspaceError(message: "FAIL: guest terminals") }
        let claude = AgentProcess.find(under: guest.root, fallbackDirectory: "/fallback", homes: homes, table: guest.table)
        try require(claude?.agent == .claude && claude?.sessionID == nil && claude?.transcriptPath == nil,
                    "A .claude link planted in the environment's home never reads the Mac's sessions")
        let codex = AgentProcess.find(under: codexRoot.root, fallbackDirectory: "/fallback", homes: homes, table: codexRoot.table)
        try require(codex?.agent == .codex && codex?.transcriptPath == nil, "A .codex link planted in the home never exposes the Mac's rollouts")
        try require(ClaudeSessionFiles.running(in: homes.claudeSessions, cwd: cwd, snapshot: snapshot, pathMap: map).isEmpty,
                    "Running sessions are never read through a planted link")
        let index = ConversationIndex(homes: homes, listRunningSessions: { _ in [] })
        let linkedConversations = await index.conversations(at: home.path + "/Developer/repo")
        try require(linkedConversations.isEmpty, "Conversations are never listed through a planted link")

        try fm.removeItem(at: home.appendingPathComponent(".claude"))
        try fm.copyItem(at: mac.appendingPathComponent(".claude"), to: home.appendingPathComponent(".claude"))
        try fm.removeItem(at: home.appendingPathComponent(".claude/sessions/77.json"))
        try fm.createSymbolicLink(at: home.appendingPathComponent(".claude/sessions/77.json"),
                                  withDestinationURL: mac.appendingPathComponent(".claude/sessions/77.json"))
        try require(AgentProcess.find(under: guest.root, fallbackDirectory: "/fallback", homes: homes, table: guest.table)?.sessionID == nil,
                    "A session file linked to the Mac is never read")
        try fm.removeItem(at: home.appendingPathComponent(".claude/sessions/77.json"))
        try fm.copyItem(at: mac.appendingPathComponent(".claude/sessions/77.json"), to: home.appendingPathComponent(".claude/sessions/77.json"))
        let confined = AgentProcess.find(under: guest.root, fallbackDirectory: "/fallback", homes: homes, table: guest.table)
        try require(confined?.sessionID == sessionID && confined?.transcriptPath == home.path + "/.claude/projects/-home-heka-Developer-repo/\(sessionID).jsonl",
                    "The environment's own session files are still read")
        let ownConversations = await index.conversations(at: home.path + "/Developer/repo")
        try require(ownConversations.map(\.sessionID) == [sessionID], "The environment's own conversations are listed")

        let journal = home.appendingPathComponent(".claude/projects/-home-heka-Developer-repo/\(sessionID).jsonl")
        try fm.removeItem(at: journal)
        try fm.createSymbolicLink(at: journal, withDestinationURL: mac.appendingPathComponent(".claude/projects/-home-heka-Developer-repo/\(sessionID).jsonl"))
        let freshConversations = await ConversationIndex(homes: homes, listRunningSessions: { _ in [] }).conversations(at: home.path + "/Developer/repo")
        try require(freshConversations.isEmpty && map.confinedHostPath(journal.path) == nil,
                    "A transcript linked to the Mac is never read")
        try require(map.contents(of: journal.path, limit: 1_000) == nil
                    && map.contents(of: home.appendingPathComponent(".claude/sessions/77.json").path, limit: 1_000) != nil
                    && map.contents(of: home.appendingPathComponent(".claude/sessions/77.json").path, limit: 4) == nil
                    && map.contents(of: mac.appendingPathComponent(".claude/sessions/77.json").path, limit: 1_000) == nil,
                    "Environment files are read without links, within the size limit and only inside the home")
        try require(EnvironmentPathGuard.hasSymbolicLink(in: journal.path, below: home.path)
                    && !EnvironmentPathGuard.hasSymbolicLink(in: home.appendingPathComponent("Developer/repo").path, below: home.path),
                    "Links below a home are detected component by component")
        try require(EnvironmentPathMap.identity.confinedHostPath("/anywhere") == "/anywhere" && EnvironmentPathMap.unreachable.confinedHostPath(home.path) == nil,
                    "This Mac's paths are unchanged and an unreachable environment reads nothing")
        print("PASS agent files stay inside the environment")
    }

    private static func guestFiles(in root: URL) async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let base = URL(fileURLWithPath: WorkspacePath.canonical(root), isDirectory: true)
        let home = base.appendingPathComponent("home", isDirectory: true)
        let mac = base.appendingPathComponent("mac", isDirectory: true)
        let subagents = home.appendingPathComponent(".claude/projects/-home-heka-repo/session/subagents", isDirectory: true)
        try fm.createDirectory(at: subagents, withIntermediateDirectories: true)
        try fm.createDirectory(at: mac, withIntermediateDirectories: true)
        let map = EnvironmentPathMap(hostHome: home.path)
        let regular = home.appendingPathComponent("regular.jsonl")
        let fifo = home.appendingPathComponent("fifo.jsonl")
        let sparse = home.appendingPathComponent("sparse.json")
        let secret = mac.appendingPathComponent("secret.jsonl")
        try Data("{\"type\":\"user\"}\n".utf8).write(to: regular)
        try Data("secret\n".utf8).write(to: secret)
        try require(mkfifo(fifo.path, 0o600) == 0, "Create a FIFO in the guest home")
        try require(fm.createFile(atPath: sparse.path, contents: nil) && truncate(sparse.path, 1 << 30) == 0, "Create a sparse file in the guest home")
        try fm.createSymbolicLink(at: home.appendingPathComponent("linked.jsonl"), withDestinationURL: secret)
        try fm.createSymbolicLink(at: home.appendingPathComponent("dangling.jsonl"), withDestinationURL: mac.appendingPathComponent("missing.jsonl"))
        try fm.createSymbolicLink(at: home.appendingPathComponent("outside"), withDestinationURL: mac)

        try require(map.openFile(regular.path) != nil && map.openFile(fifo.path) == nil
                    && map.openFile(home.appendingPathComponent("linked.jsonl").path) == nil
                    && map.openFile(home.appendingPathComponent("outside/secret.jsonl").path) == nil
                    && map.openFile(secret.path) == nil,
                    "Guest files open only as regular files reached without links, and a FIFO never blocks")
        try require(map.contents(of: sparse.path, limit: 1_048_576) == nil && map.contents(of: fifo.path, limit: 1_048_576) == nil,
                    "Oversized and special guest files are refused")
        try require(EnvironmentPathGuard.canonical(home.appendingPathComponent("dangling.jsonl").path) == nil
                    && map.confinedHostPath(home.appendingPathComponent("dangling.jsonl").path) == nil
                    && EnvironmentPathGuard.canonical(home.appendingPathComponent("new/file.jsonl").path) == home.path + "/new/file.jsonl",
                    "A dangling link is refused while a missing tail still resolves")
        guard let handle = map.openFile(regular.path) else { throw WorkspaceError(message: "FAIL: open the regular guest file") }
        try fm.removeItem(at: regular)
        try fm.createSymbolicLink(at: regular, withDestinationURL: secret)
        try require(String(decoding: try handle.readToEnd() ?? Data(), as: UTF8.self).contains("user"),
                    "A file opened once keeps being read after the guest swaps its path for a link")

        try require(mkfifo(subagents.appendingPathComponent("agent-a.jsonl").path, 0o600) == 0, "Create a FIFO subagent journal")
        try Data("{\"type\":\"assistant\"}\n".utf8).write(to: subagents.appendingPathComponent("agent-b.jsonl"))
        try require(mkfifo(subagents.appendingPathComponent("agent-b.meta.json").path, 0o600) == 0, "Create a FIFO subagent metadata file")
        try Data("{\"type\":\"assistant\"}\n".utf8).write(to: subagents.appendingPathComponent("agent-c.jsonl"))
        try require(fm.createFile(atPath: subagents.appendingPathComponent("agent-c.meta.json").path, contents: nil)
                    && truncate(subagents.appendingPathComponent("agent-c.meta.json").path, 1 << 30) == 0, "Create an oversized subagent metadata file")
        try Data(#"{"description":"Review"}"#.utf8).write(to: subagents.appendingPathComponent("agent-d.meta.json"))
        try Data("{\"type\":\"assistant\"}\n".utf8).write(to: subagents.appendingPathComponent("agent-d.jsonl"))
        let listed = await ClaudeSubagents().list(in: subagents, since: .distantPast, pathMap: map)
        try require(listed.count == 4 && listed.filter { $0.title == "Review" }.count == 1,
                    "Subagents are listed without blocking on a FIFO or reading oversized metadata")

        let fifoDatabase = home.appendingPathComponent("opencode.db")
        try require(mkfifo(fifoDatabase.path, 0o600) == 0, "Create a FIFO database")
        try require(SessionDatabase(fifoDatabase, pathMap: map) == nil && OpenCodeSessions.read(fifoDatabase, pathMap: map) == nil,
                    "A FIFO in place of a guest database is refused without blocking")
        let linkedDatabase = home.appendingPathComponent("linked.db")
        try fm.createSymbolicLink(at: linkedDatabase, withDestinationURL: secret)
        try require(SessionDatabase(linkedDatabase, pathMap: map) == nil, "A guest database linked to the Mac is refused")
        let database = home.appendingPathComponent("state_5.sqlite")
        var writer: OpaquePointer?
        try require(sqlite3_open(database.path, &writer) == SQLITE_OK, "Open the guest database")
        defer { sqlite3_close(writer) }
        let sql = "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE threads(id TEXT); INSERT INTO threads VALUES ('in-wal');"
        try require(sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK, "Write the guest database in WAL mode")
        try require(fm.fileExists(atPath: database.path + "-wal"), "The guest database keeps a write-ahead log")
        let rows = SessionDatabase(database, pathMap: map)?.rows("SELECT id FROM threads")
        let staging = (try? fm.contentsOfDirectory(atPath: base.appendingPathComponent("staging").path)) ?? []
        try require(rows == [["id": "in-wal"]] && staging.isEmpty, "A guest database is read from host-only links, including its log, then cleaned up")
        try require(SessionDatabase(database, pathMap: .unreachable) == nil, "An unreachable environment reads no database")
        print("PASS guest files are read without blocking, links or unbounded sizes")
    }

    private static func homes() throws {
        let mac = URL(fileURLWithPath: "/Users/me", isDirectory: true)
        let main = AgentHomes.main(home: mac, environment: [:])
        try require(main.claudeConfig.path == "/Users/me/.claude" && main.codexHome.path == "/Users/me/.codex"
                    && main.copilotHome.path == "/Users/me/.copilot" && main.openCodeData.path == "/Users/me/.local/share/opencode"
                    && main.openCodeState.path == "/Users/me/.local/state/opencode" && main.isMain, "This Mac's agent homes")
        try require(main.watchedDirectories == ["/Users/me/.claude/projects", "/Users/me/.codex/sessions", "/Users/me/.copilot/session-state",
                                                "/Users/me/.local/share/opencode"], "This Mac watches the same journal folders as before")
        let configured = AgentHomes.main(home: mac, environment: ["CLAUDE_CONFIG_DIR": "/c", "CODEX_HOME": "/x", "XDG_DATA_HOME": "/d", "XDG_STATE_HOME": ""])
        try require(configured.claudeConfig.path == "/c" && configured.codexHome.path == "/x" && configured.openCodeData.path == "/d/opencode"
                    && configured.openCodeState.path == "/Users/me/.local/state/opencode", "This Mac follows the agents' home variables")
        try require(main.lookupPath(forHost: "/Users/me/repo") == "/Users/me/repo", "This Mac looks conversations up by their own path")

        let home = URL(fileURLWithPath: "/Env/home", isDirectory: true)
        let map = EnvironmentPathMap(hostHome: home.path, volumes: [(containerPath: "/shared/docs", hostPath: "/Volumes/docs")])
        let environment = AgentHomes.environment(hostHome: home, pathMap: map, variables: ["CODEX_HOME": "/shared/docs/codex", "CLAUDE_CONFIG_DIR": "/etc/claude"])
        try require(environment.claudeConfig.path == "/Env/home/.claude" && environment.codexHome.path == "/Volumes/docs/codex"
                    && environment.openCodeData.path == "/Env/home/.local/share/opencode" && !environment.isMain,
                    "An environment's agent homes live in its home, and its variables are mapped to the Mac")
        try require(environment.lookupPath(forHost: "/Env/home/Developer/repo") == "/home/heka/Developer/repo",
                    "An environment looks conversations up by their container path")
        print("PASS agent homes")
    }

    private static func signals() throws {
        let environment = HekaEnvironment(containerNamed: "Work")
        let target = EnvironmentTarget(environment: environment, spec: environment.container!, engine: FakeContainerEngine(),
                                       pathMap: EnvironmentPathMap(hostHome: "/Env/home"), hostHome: URL(fileURLWithPath: "/Env/home"))
        guard let exec = ContainerLaunch.signal(SIGTERM, group: 42, target: target) else { throw WorkspaceError(message: "FAIL: signal") }
        try require(try ContainerArguments.exec(exec) == ["exec", "-u", "heka", environment.container!.containerName, "kill", "-s", "TERM", "--", "-42"],
                    "Signals reach the guest process group through container exec")
        try require(ContainerLaunch.signal(SIGKILL, group: 1, target: target) == nil && ContainerLaunch.signal(SIGUSR1, group: 9, target: target) == nil,
                    "The guest init and unknown signals are never signalled")
        let invocation = try ContainerLaunch.invocation(ContainerLaunch.Terminal(hostDirectory: "/Env/home/Developer", terminalID: terminalID), target: target)
        try require(invocation.executable == FakeContainerEngine().executable.path && invocation.arguments.first == "exec"
                    && invocation.arguments.contains("/home/heka/Developer"), "The PTY runs the container CLI")
        print("PASS container signals")
    }

    private static func writeProcess(_ pid: Int, comm: String, parent: Int, group: Int, foreground: Int, start: Int, tty: Int = 34816,
                                     arguments: [String], environment: [String], directory: URL?, files: [String] = [], in proc: URL) throws {
        let folder = proc.appendingPathComponent("\(pid)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("fd"), withIntermediateDirectories: true)
        try "\(pid) (\(comm)) S \(parent) \(group) \(group) \(tty) \(foreground) 4194560 0 0 0 0 0 0 0 0 20 0 1 0 \(start) 1000 100\n"
            .write(to: folder.appendingPathComponent("stat"), atomically: true, encoding: .utf8)
        try Data(arguments.flatMap { Array($0.utf8) + [0] }).write(to: folder.appendingPathComponent("cmdline"))
        try Data(environment.flatMap { Array($0.utf8) + [0] }).write(to: folder.appendingPathComponent("environ"))
        if let directory { try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("cwd").path, withDestinationPath: directory.path) }
        for (index, file) in files.enumerated() {
            try FileManager.default.createSymbolicLink(atPath: folder.appendingPathComponent("fd/\(index + 3)").path, withDestinationPath: file)
        }
    }

    private static func probeScript(in root: URL) async throws {
        let proc = root.appendingPathComponent("proc", isDirectory: true)
        let repo = root.appendingPathComponent("work/re\tpo", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: proc, withIntermediateDirectories: true)
        try "cpu  1 2 3\nbtime 1764900000\nprocesses 10\n".write(to: proc.appendingPathComponent("stat"), atomically: true, encoding: .utf8)
        let marker = "HEKA_TERMINAL_ID=\(terminalID.uuidString)"
        try writeProcess(1, comm: "vminitd", parent: 0, group: 1, foreground: -1, start: 1, tty: 0, arguments: ["/sbin/vminitd"], environment: [],
                         directory: nil, in: proc)
        try writeProcess(2, comm: "kthreadd", parent: 0, group: 0, foreground: -1, start: 1, tty: 0, arguments: [], environment: [], directory: nil, in: proc)
        try writeProcess(40, comm: "bash", parent: 1, group: 40, foreground: 77, start: 500, arguments: ["/bin/bash", "-l"],
                         environment: ["PATH=/x", marker, "HOME=/home/heka"], directory: repo, in: proc)
        try writeProcess(77, comm: "odd) name", parent: 40, group: 77, foreground: 77, start: 900,
                         arguments: ["node", "/home/heka/.local/bin/claude", "--append", "a\tb\\c\nd", ""],
                         environment: [marker, "HEKA_LAUNCH_ID=launch-1", "CLAUDE_CONFIG_DIR=/home/heka/.claude-alt", "SECRET=hidden"], directory: repo, in: proc)
        try writeProcess(91, comm: "codex", parent: 40, group: 91, foreground: 77, start: 950, arguments: ["codex", "exec"],
                         environment: [marker, "CODEX_HOME=/home/heka/.codex"], directory: repo.deletingLastPathComponent(),
                         files: ["/home/heka/.codex/sessions/2026/12/05/\(rolloutName)", "/home/heka/notes.txt"], in: proc)
        try FileManager.default.createDirectory(at: proc.appendingPathComponent("95"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: proc.appendingPathComponent("self"), withIntermediateDirectories: true)

        for shell in ["/bin/sh", "/bin/dash"] where FileManager.default.isExecutableFile(atPath: shell) {
            let received = Recorder<ProcessSnapshot>()
            let probe = ContainerProcessProbe(backoff: .init(initial: .milliseconds(100), maximum: .milliseconds(200)), launch: {
                try RuntimeProcess(executable: RuntimeExecutable(path: shell, searchPath: nil), arguments: Array(ContainerProcessProbe.command().dropFirst()),
                                   directory: root.path, environment: ["HEKA_PROBE_PROC": proc.path, "HEKA_PROBE_INTERVAL": "0.2"])
            }) { snapshot in received.append(snapshot) }
            await probe.start()
            let deadline = ContinuousClock.now + .seconds(10)
            while received.all.count < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
            await probe.stop()
            let stillRunning = await probe.isRunning
            try require(!stillRunning, "The probe stops")
            let snapshots = received.all
            try require(snapshots.count >= 2, "\(shell) prints a snapshot every interval")
            let snapshot = snapshots[1]
            let resolved = realpath(repo.path, nil).map { pointer in defer { free(pointer) }; return String(cString: pointer) } ?? repo.path
            try require(Set(snapshot.entries.keys) == [1, 40, 77, 91], "\(shell) lists live processes, skipping kernel threads and vanished ones")
            try require(snapshot.bootTime == 1_764_900_000 && snapshot.clockTicks > 0 && snapshot.entries[77]?.startTicks == 900,
                        "\(shell) reports the boot time and start ticks")
            try require(snapshot.entries[77]?.name == "odd) name" && snapshot.entries[77]?.directory == resolved,
                        "\(shell) reads names with parentheses and directories with tabs")
            try require(snapshot.entries[77]?.arguments == ["node", "/home/heka/.local/bin/claude", "--append", "a\tb\\c\nd", ""],
                        "\(shell) encodes arguments safely, empty ones included")
            try require(snapshot.entries[77]?.environment == ["HEKA_TERMINAL_ID": terminalID.uuidString, "HEKA_LAUNCH_ID": "launch-1",
                                                              "CLAUDE_CONFIG_DIR": "/home/heka/.claude-alt"],
                        "\(shell) reports only the variables Heka needs")
            try require(snapshot.entries[91]?.openFiles == ["/home/heka/.codex/sessions/2026/12/05/\(rolloutName)"]
                        && snapshot.entries[77]?.openFiles.isEmpty == true, "\(shell) reports agent journals only")
            try require(snapshot.entries[40]?.terminalGroup == 77 && snapshot.entries[1]?.terminal == 0 && snapshot.entries[1]?.directory == nil,
                        "\(shell) reports the terminal's foreground group")
            try require(snapshot.root(marked: "HEKA_TERMINAL_ID", value: terminalID.uuidString) == 40, "\(shell) finds the terminal's shell")
            print("PASS container probe script (\(URL(fileURLWithPath: shell).lastPathComponent))")
        }
    }

    private static func probeRegistry() async throws {
        let environment = HekaEnvironment(containerNamed: "Work")
        let target = EnvironmentTarget(environment: environment, spec: environment.container!, engine: FakeContainerEngine(),
                                       pathMap: EnvironmentPathMap(hostHome: "/Env/home"), hostHome: URL(fileURLWithPath: "/Env/home"))
        let launches = Recorder<Int>()
        let text = fixture.replacingOccurrences(of: "noise before the first snapshot\n", with: "")
        let probes = ContainerProcessProbes(backoff: .init(initial: .milliseconds(50), maximum: .milliseconds(100))) { _ in
            {
                launches.append(1)
                return try RuntimeProcess(executable: RuntimeExecutable(path: "/bin/sh", searchPath: nil),
                                          arguments: ["-c", "printf '%s\\n' \"$1\"; sleep 0.3", "probe", text], directory: "/")
            }
        }
        probes.retain([target])
        let deadline = ContinuousClock.now + .seconds(5)
        while probes.snapshot(for: environment.id) == nil || launches.all.count < 2, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(probes.snapshot(for: environment.id)?.entries[77]?.name == "claude", "The registry publishes the probe's snapshots")
        try require(launches.all.count >= 2, "A probe that exits is restarted")
        try require(probes.environmentIDs == [environment.id], "One probe runs per environment with a terminal")
        probes.retain([])
        try require(probes.snapshot(for: environment.id) == nil && probes.environmentIDs.isEmpty, "The probe stops with the environment's last terminal")
        try await Task.sleep(for: .milliseconds(400))
        let stopped = launches.all.count
        try await Task.sleep(for: .milliseconds(400))
        try require(launches.all.count == stopped, "A stopped probe isn't restarted")
        print("PASS container probe registry")
    }
}

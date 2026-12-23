import CoreGraphics
import Foundation

@main struct CoreTests {
    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw WorkspaceError(message: "FAIL: " + message) }
    }

    static func main() async throws {
        setbuf(stdout, nil)
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("heka-tests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let importRoot = root.appendingPathComponent("Projects with spaces")
        for name in ["API", "Frontend", ".hidden", "Example.app"] {
            try fm.createDirectory(at: importRoot.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data("text".utf8).write(to: importRoot.appendingPathComponent("notes.txt"))
        let children = try WorkspaceDisk.childDirectories(of: importRoot)
        try require(children.map(\.lastPathComponent) == ["API", "Frontend"], "Import only immediate visible directories, excluding app packages and files")
        print("PASS folder import")

        try BrowserTests.addresses()
        try BrowserTests.selections()
        try BrowserTests.failures()
        try BrowserTests.coding()
        try BrowserTests.commands()
        try BrowserTests.benchmark()

        try AgentCatalogTests.run()
        try await CoordinationTests.run(in: root.appendingPathComponent("coordination-tests", isDirectory: true))

        try await EnvironmentTerminalTests.run(in: root.appendingPathComponent("environment-terminals", isDirectory: true))

        let terminalEnvironment = LoginShell.terminalEnvironment(inheriting: ["PATH": "/bin", "CLAUDECODE": "1", "CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_PID": "4",
                                                                    "CLAUDE_CONFIG_DIR": "/c", "HEKA_TERMINAL_ID": "x", "HEKA_INSTANCE": "/i", "HEKA_STATE_DIRECTORY": "/s"])
        try require(terminalEnvironment == ["PATH": "/bin", "CLAUDE_CONFIG_DIR": "/c", "HEKA_STATE_DIRECTORY": "/s"], "Terminals drop the agent session variables inherited by Heka")
        print("PASS inherited terminal environment")

        var gate = ChangeGate<[String]>()
        try require(gate.isUrgent(["idle"]), "The first value is flushed at once")
        try require(!gate.isUrgent(["idle"]), "A repeated value is coalesced")
        try require(gate.isUrgent(["running"]) && gate.isUrgent(["approval"]), "Every state change is flushed at once and in order")
        try require(!gate.isUrgent(["approval"]), "Deltas within a state are coalesced after a transition")
        try require(gate.isUrgent(["idle"]), "The end of a turn is flushed at once")
        print("PASS native change coalescing gate")

        try require(LoginShell.session(running: [], keepingShell: false, shell: "/opt/homebrew/bin/fish")
                    == LoginShell.Invocation(executable: "/opt/homebrew/bin/fish", arguments: ["-l"]), "A plain terminal starts the user's shell as a login shell")
        try require(LoginShell.session(running: ["claude", "--resume", "x"], keepingShell: true, shell: "/bin/bash")
                    == LoginShell.Invocation(executable: "/bin/bash", arguments: ["-l", "-i", "-c", "trap : INT; \"$@\"; exec \"$0\" -l", "/bin/bash", "claude", "--resume", "x"]),
                    "A POSIX shell runs a resumed command, then stays open")
        try require(LoginShell.session(running: ["codex"], keepingShell: false, shell: "/bin/zsh")
                    == LoginShell.Invocation(executable: "/bin/zsh", arguments: ["-l", "-i", "-c", "exec \"$@\"", "heka", "codex"]),
                    "A POSIX shell runs a command in place")
        for shell in ["/opt/homebrew/bin/fish", "/bin/tcsh", "/bin/csh", "/usr/local/bin/nu"] {
            try require(LoginShell.session(running: ["claude"], keepingShell: true, shell: shell)
                        == LoginShell.Invocation(executable: LoginShell.scriptRunner, arguments: ["-l", "-i", "-c", "trap : INT; \"$@\"; exec \"$0\" -l", shell, "claude"]),
                        "A non-POSIX shell (\(shell)) runs the command through zsh, then opens itself")
            try require(LoginShell.running("command -v claude", shell: shell).executable == LoginShell.scriptRunner, "Scripts never run in a non-POSIX shell")
        }
        try require(LoginShell.isPOSIX("/bin/sh") && LoginShell.isPOSIX("/opt/homebrew/bin/bash") && !LoginShell.isPOSIX("/bin/tcsh"), "Recognise POSIX shells")
        let fishPath = "/Users/me/.local/bin:/opt/homebrew/bin:/usr/bin:/bin"
        try require(LoginShell.variableProbe("PATH", marker: "HEKA-1", shell: "/opt/homebrew/bin/fish")
                    == LoginShell.Invocation(executable: "/opt/homebrew/bin/fish", arguments: ["-l", "-i", "-c", "echo HEKA-1; printenv PATH"])
                    && LoginShell.variableProbe("PATH", marker: "HEKA-1", shell: "/bin/tcsh")
                    == LoginShell.Invocation(executable: "/bin/tcsh", arguments: ["-c", "echo HEKA-1; printenv PATH"])
                    && LoginShell.variableProbe("PATH", marker: "HEKA-1", shell: "/bin/zsh")
                    == LoginShell.Invocation(executable: "/bin/zsh", arguments: ["-l", "-i", "-c", "printf '%s' \"$1\"; printenv \"$2\"", "heka", "HEKA-1", "PATH"]),
                    "PATH is read from the user's own shell, fish and tcsh included")
        try require(LoginShell.value(after: "HEKA-1", in: "Welcome to fish\nHEKA-1\n\(fishPath)\n") == fishPath
                    && LoginShell.value(after: "HEKA-1", in: "HEKA-1\n") == nil && LoginShell.value(after: "HEKA-1", in: fishPath) == nil,
                    "Read the variable printed after the marker, ignoring startup output")
        try require(LoginShell.running("command -v claude", shell: "/opt/homebrew/bin/fish", searchPath: fishPath)
                    == LoginShell.Invocation(executable: "/usr/bin/env", arguments: ["PATH=" + fishPath, LoginShell.scriptRunner, "-l", "-i", "-c", "command -v claude"])
                    && LoginShell.running("command -v claude", shell: "/bin/bash", searchPath: fishPath)
                    == LoginShell.Invocation(executable: "/bin/bash", arguments: ["-l", "-i", "-c", "command -v claude"]),
                    "The zsh runner of a non-POSIX shell receives the PATH read from that shell")
        try require(LoginShell.combinedPath("/heka/bin:/usr/bin:/bin", adding: fishPath) == "/heka/bin:" + fishPath
                    && LoginShell.combinedPath("/heka/bin:/usr/bin", adding: nil) == "/heka/bin:/usr/bin"
                    && LoginShell.combinedPath(nil, adding: fishPath) == fishPath,
                    "A launched command keeps Heka's own PATH entries and adds the shell's")
        try require(LoginShell.cachedSearchPath(shell: "/nonexistent/fish") == nil, "No PATH is cached before it was read")
        let resumed = LoginShell.SessionShell(command: ["claude", "--resume", "x"], keepingShell: true)
        try require(resumed == .afterCommand
                    && !resumed.isRunning { ["/bin/zsh", "-l", "-i", "-c", "trap : INT; \"$@\"; exec \"$0\" -l", "/bin/zsh", "claude", "--resume", "x"] }
                    && resumed.isRunning { ["/bin/zsh", "-l"] } && resumed.isRunning { ["/opt/homebrew/bin/fish", "-l"] }
                    && !resumed.isRunning { [] },
                    "A resumed session is at the shell prompt only once the resume command ended")
        try require(LoginShell.SessionShell(command: [], keepingShell: false).isRunning { ["/bin/zsh", "-l", "-i", "-c", "x"] }
                    && !LoginShell.SessionShell(command: ["codex"], keepingShell: false).isRunning { ["/bin/zsh", "-l"] },
                    "A plain terminal is a shell, a command terminal never is")
        print("PASS login shell invocations")

        try require("ls\u{1b}[201~; rm -rf ~\u{07}\u{9b}\u{7f}\tok\r\nnext é".bracketedPasteSafe == "ls[201~; rm -rf ~\tok\r\nnext é",
                    "A bracketed paste keeps tabs and line breaks and drops other control characters")
        let linkFolder = root.appendingPathComponent("links")
        try fm.createDirectory(at: linkFolder.appendingPathComponent("Tool.app"), withIntermediateDirectories: true)
        let note = linkFolder.appendingPathComponent("note.swift")
        try Data("text".utf8).write(to: note)
        let script = linkFolder.appendingPathComponent("run")
        try Data("#!/bin/sh\n".utf8).write(to: script)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try Data("text".utf8).write(to: linkFolder.appendingPathComponent("open.command"))
        let refused = ["Tool.jar", "Main.class", "Run.scpt", "Run.applescript", "Setup.pkg", "Setup.mpkg", "Disk.dmg", "Saver.saver", "Profile.mobileconfig"]
        let documents = ["README.md", "notes.txt", "Report.pdf", "Photo.png", "main.swift"]
        for name in refused + documents { try Data("text".utf8).write(to: linkFolder.appendingPathComponent(name)) }
        try require(refused.allSatisfy { TerminalLink(linkFolder.appendingPathComponent($0).path) == nil },
                    "Files whose default application runs code never open")
        try require(documents.allSatisfy { TerminalLink(linkFolder.appendingPathComponent($0).path) != nil }, "Documents and source files open")
        try require(TerminalLink("https://example.com/a?b=1") == .web(URL(string: "https://example.com/a?b=1")!)
                    && TerminalLink("HTTP://example.com")?.url.absoluteString == "HTTP://example.com", "Web links open")
        try require(TerminalLink(note.path + ":12:4") == .file(URL(fileURLWithPath: note.path)) && TerminalLink(note.absoluteString) == .file(URL(fileURLWithPath: note.path))
                    && TerminalLink(linkFolder.path) == .file(URL(fileURLWithPath: linkFolder.path)), "Existing files and folders open")
        try require(["javascript:alert(1)", "x-apple.systempreferences:com.apple.preference.security", "ssh://host", "vscode://x/y", "mailto:me@example.com",
                     "http:///nohost", script.path, script.absoluteString, linkFolder.appendingPathComponent("Tool.app").path,
                     linkFolder.appendingPathComponent("open.command").path, "/bin/ls", "relative/path.swift:3", linkFolder.path + "/missing"]
                        .allSatisfy { TerminalLink($0) == nil }, "Other schemes, executables, applications and launchers never open")
        print("PASS terminal paste and links")

        let folder = ProjectFolder(name: "Équipe mobile")
        let project = Project(url: children[0], folderID: folder.id, terminals: [TerminalRecord(name: "Terminal")])
        let selection = project.worktrees[0].terminals[0].id
        let state = Workspace(folders: [folder], projects: [project], selection: selection, collapsed: [project.id])
        let stateFile = root.appendingPathComponent("state/workspace.json")
        try WorkspaceDisk.save(state, to: stateFile)
        let loaded = try WorkspaceDisk.load(from: stateFile)
        try require(loaded == state, "Round-trip IDs, grouping, expansion and terminal selection")
        try Data("broken".utf8).write(to: stateFile)
        do { _ = try WorkspaceDisk.load(from: stateFile); throw WorkspaceError(message: "FAIL: corrupt state accepted") }
        catch is DecodingError {}
        let preserved = try Data(contentsOf: stateFile)
        try require(preserved == Data("broken".utf8), "Corrupt data preserved")
        print("PASS persistence and corrupt file protection")

        try WorkspaceDisk.save(state, to: stateFile)
        let legacyText = try String(contentsOf: stateFile, encoding: .utf8)
        try require(!legacyText.contains("environmentID") && !legacyText.contains("environmentViews"), "A workspace without environments keeps the old format")
        let legacyWorkspace = Data(#"{"version":1,"projects":[{"id":"\#(project.id)","name":"app","path":"/work/app","worktrees":[]}],"selection":null}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(Workspace.self, from: legacyWorkspace)
        try require(decodedLegacy.projects.first?.environmentID == nil && decodedLegacy.projects.first?.environment == HekaEnvironment.mainID
                    && decodedLegacy.environmentViews.isEmpty, "Projects without an environment belong to This Mac")
        let environmentID = UUID()
        let placed = Project(url: children[0], terminals: [TerminalRecord(name: "Terminal")], environmentID: environmentID)
        let placedTerminal = placed.worktrees[0].terminals[0]
        let views = [environmentID: EnvironmentView(selection: placedTerminal.id, collapsed: [placed.id])]
        let environmentState = Workspace(folders: [folder], projects: [project, placed], selection: selection, collapsed: [project.id], environmentViews: views)
        try WorkspaceDisk.save(environmentState, to: stateFile)
        let reloaded = try WorkspaceDisk.load(from: stateFile)
        try require(reloaded == environmentState, "Environment projects and views round-trip")
        try require(environmentState.projects(in: environmentID).map(\.id) == [placed.id]
                    && environmentState.projects(in: HekaEnvironment.mainID).map(\.id) == [project.id], "Projects are listed per environment")
        try require(Project(url: children[0], environmentID: HekaEnvironment.mainID).environmentID == nil, "This Mac is stored as no environment")
        let placedContext = TerminalContext(project: placed, worktree: placed.worktrees[0], terminal: placedTerminal)
        try require(placedContext.environmentID == environmentID && !placedContext.isInMainEnvironment
                    && TerminalContext(terminalID: selection, in: environmentState.projects)?.environmentID == HekaEnvironment.mainID
                    && TerminalContext(terminalID: placedTerminal.id, in: environmentState.projects)?.environmentID == environmentID
                    && TerminalContext(floating: FloatingTerminal.Pane(path: "/one")).environmentID == HekaEnvironment.mainID,
                    "Terminal contexts carry their project's environment")
        let badViews = Data(#"{"projects":[],"environmentViews":{"not-a-uuid":{"selection":null},"\#(environmentID)":{"selection":"bad","collapsed":[]}}}"#.utf8)
        let decodedViews = try JSONDecoder().decode(Workspace.self, from: badViews).environmentViews
        try require(decodedViews == [environmentID: EnvironmentView()],
                    "Unreadable environment views are dropped")
        let badEnvironment = Data(#"{"projects":[{"id":"\#(project.id)","name":"app","path":"/work/app","worktrees":[],"environmentID":"bad"}]}"#.utf8)
        do { _ = try JSONDecoder().decode(Workspace.self, from: badEnvironment); throw WorkspaceError(message: "FAIL: a malformed environment was accepted") }
        catch is DecodingError {}
        print("PASS workspace environments")

        var floating = FloatingTerminal()
        let first = floating.addTab(path: "/one")
        let second = floating.addTab(path: "/two")
        try require(floating.tabs.count == 2 && floating.focusedID == second.id, "A new floating tab gets the focus")
        let right = try floating.split(second.id, axis: .horizontal, path: "/two").unwrapped()
        try require(floating.selectedTab?.layout.terminalIDs == [second.id, right.id] && floating.focusedID == right.id, "Splitting focuses the new pane in the same tab")
        floating.selectTab(offset: 1)
        try require(floating.focusedID == first.id, "Next tab wraps around")
        floating.selectTab(offset: -1)
        try require(floating.focusedID == right.id, "Selecting a tab restores its last focused pane")
        floating.selectTab(at: 0)
        try require(floating.focusedID == first.id, "Selecting a tab by index focuses its pane")
        floating.selectTab(at: 2)
        floating.selectTab(at: -1)
        try require(floating.focusedID == first.id, "Selecting a missing tab changes nothing")
        floating.selectTab(at: 1)
        try require(floating.focusedID == right.id, "Selecting a tab by index restores its last focused pane")
        let beforeFocusChange = floating
        floating.focus(second.id)
        floating.select(floating.tabs[0])
        try require(floating.hasSameLayout(as: beforeFocusChange) && floating != beforeFocusChange, "Focus and tab changes keep the persisted layout")
        var restructured = floating
        restructured.addTab(path: "/three")
        try require(!restructured.hasSameLayout(as: floating), "A new tab changes the persisted layout")
        restructured = floating
        restructured.split(first.id, axis: .vertical, path: "/one")
        try require(!restructured.hasSameLayout(as: floating), "A split changes the persisted layout")
        restructured = floating
        restructured.close(second.id)
        try require(!restructured.hasSameLayout(as: floating), "Closing a pane changes the persisted layout")
        floating.select(floating.tabs[1])
        let encodedFloating = try JSONEncoder().encode(floating)
        let persistedKeys = try (JSONSerialization.jsonObject(with: encodedFloating) as? [String: Any]).unwrapped().keys
        try require(Set(persistedKeys) == ["panes", "tabs", "focusHistory"], "The floating terminal persists its panes, tabs and focus order")
        let decodedFloating = try JSONDecoder().decode(FloatingTerminal.self, from: encodedFloating)
        try require(decodedFloating == floating && decodedFloating.focusedID == second.id && decodedFloating.selectedTab == floating.selectedTab, "Floating tabs, splits and focus round-trip")
        var reshaped = floating
        let splitTab = try reshaped.selectedTab.unwrapped()
        reshaped.close(second.id)
        try require(reshaped.tabs.map(\.id) == floating.tabs.map(\.id) && reshaped.tabs.last?.id == splitTab.id
                        && reshaped.tabs.last?.layout == .terminal(right.id), "A tab keeps its identity when its first pane closes")
        struct LegacyFloating: Encodable {
            let panes: [FloatingTerminal.Pane]
            let tabs: [TerminalLayout]
            let focusHistory: [UUID]
        }
        let legacyTabs = floating.tabs.map(\.layout)
        let legacy = try JSONDecoder().decode(FloatingTerminal.self, from: JSONEncoder().encode(LegacyFloating(panes: floating.panes, tabs: legacyTabs,
                                                                                                                 focusHistory: [second.id])))
        try require(legacy.tabs.map(\.layout) == legacyTabs && Set(legacy.tabs.map(\.id)).count == legacyTabs.count && legacy.focusedID == second.id,
                    "A floating terminal saved before tab ids still opens, each tab getting its own id")
        let floatingContext = TerminalContext(floating: FloatingTerminal.Pane(path: "/one"))
        try require(floatingContext.isFloating && floatingContext.worktree.path == "/one", "Floating terminals are told apart from workspace terminals")
        let floatingRequest = try AgentCLI.parse(["terminal", "create"], environment: [:], currentDirectory: "/one")
        try require(floatingRequest.projectID == nil && floatingRequest.worktreeID == nil && floatingRequest.directory == "/one", "Without exported IDs the CLI infers the project from the current folder")
        var merged = floating
        var workspaceTabs = FloatingTerminal()
        let adopted = workspaceTabs.addTab(path: "/other")
        merged.append(workspaceTabs)
        try require(merged.tabs == floating.tabs + workspaceTabs.tabs && merged.pane(adopted.id) == adopted && merged.focusedID == floating.focusedID,
                    "Adopting the tabs of a workspace keeps every tab and the focus")
        floating.close(right.id)
        try require(floating.selectedTab?.layout == .terminal(second.id) && floating.focusedID == second.id, "Closing a pane focuses its neighbour")
        floating.close(second.id)
        try require(floating.tabs.map(\.layout) == [.terminal(first.id)] && floating.focusedID == first.id, "Closing a tab falls back to the last used one")
        floating.close(first.id)
        try require(floating.isEmpty && floating.focusedID == nil && floating.panes.isEmpty, "Closing the last pane empties the floating terminal")
        let automationProject = UUID()
        let created = try AgentCLI.parse(["automation", "create", "--name", "Nightly", "--project", automationProject.uuidString, "--daily", "03:00", "--catch-up", "--branch", "auto/<name>-<date>", "--", "Bump", "deps"],
                                         environment: [:], currentDirectory: "/one")
        try require(created.action == "automation.create" && created.projectID == automationProject && created.text == "Bump deps" && created.automation?.catchesUp == true
                    && created.automation?.usesWorktree == true && created.automation?.daily == "03:00", "automation create parses its options and prompt")
        for bad in [["automation", "create", "--name", "A", "--daily", "03:00"],
                    ["automation", "create", "--name", "A", "--daily", "03:00", "--every", "5m", "--", "x"], ["automation", "run"], ["automation", "history", "--automation", "A", "--limit", "0"],
                    ["automation", "create", "--name", "A", "--daily", "03:00", "--skip-permissions", "--", "x"], ["automation", "update", "--automation", "A", "--skip-permissions"],
                    ["automation", "list", "--name", "A"], ["automation", "delete", "--automation", "A", "--bogus", "1"]] {
            try require((try? AgentCLI.parse(bad, environment: [:], currentDirectory: "/one")) == nil,
                        "automation rejects invalid arguments: \(bad)")
        }
        let automationHistory = try AgentCLI.parse(["automation", "history", "--automation", "Nightly", "--limit", "5"], environment: [:], currentDirectory: "/one")
        try require(automationHistory.automation?.reference == "Nightly" && automationHistory.automation?.limit == 5, "automation history parses its reference and limit")
        let updated = try AgentCLI.parse(["automation", "update", "--automation", "Nightly", "--name", "B"], environment: ["HEKA_PROJECT_ID": UUID().uuidString], currentDirectory: "/one")
        try require(updated.projectID == nil, "automation update keeps its project unless --project is given")
        print("PASS floating terminal tabs, splits and focus")

        let projectID = UUID(), worktreeID = UUID()
        let env = ["HEKA_PROJECT_ID": projectID.uuidString, "HEKA_WORKTREE_ID": worktreeID.uuidString]
        let prompt = "Don't interpolate $(touch /tmp/heka-unsafe); `echo secret`"
        let request = try AgentCLI.parse(["terminal", "create", "--name", "Review", "--", "claude", prompt], environment: env)
        try require(request.projectID == projectID && request.worktreeID == worktreeID, "Inherited agent context")
        try require(request.command == ["claude", prompt], "Exact command arguments")
        let explicitID = UUID()
        let target = try AgentCLI.parse(["terminal", "create", "--worktree", explicitID.uuidString, "--project", projectID.uuidString], environment: env)
        try require(target.worktreeID == explicitID, "Flag order independence")
        let other = try AgentCLI.parse(["terminal", "create", "--project", projectID.uuidString], environment: env)
        try require(other.worktreeID == nil, "Explicit project doesn't inherit unrelated worktree")
        do { _ = try AgentCLI.parse(["terminal", "create", "--project", "bad"], environment: env); throw WorkspaceError(message: "FAIL: invalid UUID accepted") }
        catch let error as WorkspaceError { try require(error.message.contains("Invalid"), "Reject bad IDs") }
        let childPrompt = "Fix $(x) `y`"
        let childAgent = try AgentCLI.parse(["agent", "create", "--agent", "OpenCode", "--name", "Fixer", "--model", "m1", "--effort", "high", "--mode", "plan", "--", "Fix", "$(x)", "`y`"], environment: env)
        try require(childAgent.action == "agent.create" && childAgent.agent == .openCode && childAgent.name == "Fixer" && childAgent.model == "m1"
                    && childAgent.effort == "high" && childAgent.mode == "plan" && childAgent.text == childPrompt && childAgent.projectID == projectID && childAgent.worktreeID == worktreeID
                    && childAgent.responseTimeout == 120, "agent create parses every option and joins the prompt")
        let bareAgent = try AgentCLI.parse(["agent", "create", "--agent", "claude"], environment: env)
        try require(bareAgent.agent == .claude && bareAgent.text == nil && bareAgent.model == nil && bareAgent.effort == nil && bareAgent.mode == nil, "agent create needs no prompt")
        let rawAgent = try AgentCLI.parse(["agent", "create", "--agent", "opencode", "--worktree", explicitID.uuidString], environment: env)
        try require(rawAgent.agent == .openCode && rawAgent.worktreeID == explicitID && rawAgent.projectID == nil, "agent create takes the raw value and --worktree alone")
        let projectAgent = try AgentCLI.parse(["agent", "create", "--agent", "codex", "--project", projectID.uuidString], environment: env)
        try require(projectAgent.projectID == projectID && projectAgent.worktreeID == nil, "agent create --project doesn't inherit the worktree")
        let stdinAgent = try AgentCLI.parse(["agent", "create", "--agent", "copilot", "--stdin"], environment: env)
        try require(stdinAgent.agent == .copilot && stdinAgent.text == nil, "agent create leaves --stdin to the command")
        for invalid in [["agent", "create"], ["agent", "create", "--agent", "gemini"], ["agent", "create", "--agent"], ["agent", "create", "--agent", "claude", "--project", "bad"],
                        ["agent", "create", "--agent", "claude", "--worktree", "bad"], ["agent", "create", "--agent", "claude", "--stdin", "--", "text"],
                        ["agent", "create", "--agent", "claude", "--mode"], ["agent", "send"], ["agent", "delete"]] {
            do { _ = try AgentCLI.parse(invalid, environment: env); throw WorkspaceError(message: "FAIL: accepted \(invalid)") }
            catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL"), "Reject \(invalid)") }
        }
        for (alias, rest) in [("send", ["--terminal", explicitID.uuidString, "--enter", "--", "Go"]), ("read", ["--terminal", explicitID.uuidString, "--reply"]),
                              ("wait", ["--terminal", explicitID.uuidString, "--timeout", "30"]), ("close", ["--terminal", explicitID.uuidString, "--force"])] {
            var viaAgent = try AgentCLI.parse(["agent", alias] + rest, environment: env)
            let viaTerminal = try AgentCLI.parse(["terminal", alias] + rest, environment: env)
            viaAgent.id = viaTerminal.id
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let agentJSON = try encoder.encode(viaAgent), terminalJSON = try encoder.encode(viaTerminal)
            try require(viaAgent.action == "terminal." + alias && agentJSON == terminalJSON, "agent \(alias) is terminal \(alias)")
        }
        let agentResponse = BridgeResponse(ok: true, terminalID: explicitID)
        let agentResponseJSON = String(decoding: try JSONEncoder().encode(agentResponse), as: UTF8.self)
        try require(!agentResponseJSON.contains("sessionID"), "Replies without a session ID stay unchanged")
        let groupedCreation = try AgentCLI.parse(["worktree", "create", "--branch", "stack/a", "--group", "Stack"], environment: env)
        try require(groupedCreation.group == "Stack" && groupedCreation.projectID == projectID, "worktree create accepts --group")
        let groupCreation = try AgentCLI.parse(["group", "create", "--name", "Stack", "--worktree", explicitID.uuidString, "--worktree", worktreeID.uuidString], environment: env)
        try require(groupCreation.action == "group.create" && groupCreation.name == "Stack" && groupCreation.worktreeIDs == [explicitID, worktreeID]
                    && groupCreation.projectID == nil, "group create collects its worktrees and takes their project")
        let projectGroup = try AgentCLI.parse(["group", "create", "--name", "Stack", "--project", projectID.uuidString], environment: [:])
        try require(projectGroup.projectID == projectID && projectGroup.worktreeIDs == nil, "group create targets --project")
        let groupAddition = try AgentCLI.parse(["group", "add", "--group", "Stack", "--worktree", explicitID.uuidString], environment: env)
        try require(groupAddition.action == "group.add" && groupAddition.group == "Stack" && groupAddition.worktreeIDs == [explicitID], "Parse group add")
        let groupDeletion = try AgentCLI.parse(["group", "delete", "--group", explicitID.uuidString], environment: env)
        try require(groupDeletion.action == "group.delete" && groupDeletion.group == explicitID.uuidString, "Parse group delete")
        for invalid in [["group", "create"], ["group", "add", "--group", "Stack"], ["group", "delete"], ["group", "delete", "--group", "S", "--worktree", explicitID.uuidString],
                        ["terminal", "create", "--group", "Stack"]] {
            do { _ = try AgentCLI.parse(invalid, environment: env); throw WorkspaceError(message: "FAIL: accepted \(invalid)") }
            catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL"), "Reject \(invalid)") }
        }
        do { _ = try AgentCLI.parse(["worktree", "create", "--branch", "stack/a", "--group", "  "], environment: env); throw WorkspaceError(message: "FAIL: blank --group accepted") }
        catch let error as WorkspaceError { try require(error.message.contains("--group") && !error.message.hasPrefix("FAIL"), "A blank --group is refused before creating the worktree") }
        let stack = WorktreeGroup(name: "Stack")
        var stackProject = Project(url: URL(fileURLWithPath: "/one"), terminals: [TerminalRecord(name: "Terminal")])
        stackProject.worktreeGroups = [stack]
        let otherProject = Project(url: URL(fileURLWithPath: "/two"), terminals: [TerminalRecord(name: "Terminal")])
        let groupedWorkspace = Workspace(projects: [otherProject, stackProject])
        let groupByID = try groupedWorkspace.worktreeGroup(stack.id.uuidString, in: otherProject)
        try require(groupByID?.project.id == stackProject.id, "A group UUID is found in any project")
        let groupByName = try groupedWorkspace.worktreeGroup(" Stack ", in: stackProject)
        try require(groupByName?.group.id == stack.id, "An existing group name is reused instead of creating a duplicate")
        let groupElsewhere = try groupedWorkspace.worktreeGroup("Stack", in: otherProject)
        try require(groupElsewhere == nil, "A group name is looked up in its project only")
        do { _ = try groupedWorkspace.worktreeGroup(UUID().uuidString, in: stackProject); throw WorkspaceError(message: "FAIL: unknown group UUID accepted") }
        catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL"), "An unknown group UUID is refused") }
        let deletion = try AgentCLI.parse(["worktree", "delete", "--force", "--worktree", explicitID.uuidString], environment: env)
        try require(deletion.action == "worktree.delete" && deletion.worktreeID == explicitID && deletion.force == true && deletion.deleteBranch == nil, "Parse worktree deletion")
        let branchDeletion = try AgentCLI.parse(["worktree", "delete", "--worktree", explicitID.uuidString, "--delete-branch"], environment: env)
        try require(branchDeletion.deleteBranch == true && branchDeletion.force == nil && branchDeletion.forceBranch == nil, "Parse worktree deletion with its branch")
        let forcedFiles = try AgentCLI.parse(["worktree", "delete", "--worktree", explicitID.uuidString, "--delete-branch", "--force"], environment: env)
        try require(forcedFiles.force == true && forcedFiles.forceBranch == nil, "--force discards working files but doesn't force the branch deletion")
        let forcedBranch = try AgentCLI.parse(["worktree", "delete", "--worktree", explicitID.uuidString, "--delete-branch", "--force-branch"], environment: env)
        try require(forcedBranch.forceBranch == true && forcedBranch.force == nil, "--force-branch alone forces the branch deletion")
        let removals = try [forcedBranch.branchRemoval, branchDeletion.branchRemoval, deletion.branchRemoval]
        try require(removals == [.force, .merged(confirmed: nil), .keep],
                    "--delete-branch deletes a merged branch, --force-branch any branch")
        do {
            _ = try AgentCLI.parse(["worktree", "delete", "--worktree", explicitID.uuidString, "--force-branch"], environment: env)
            throw WorkspaceError(message: "FAIL: --force-branch accepted without --delete-branch")
        } catch let error as WorkspaceError {
            try require(error.message.contains("--delete-branch") && !error.message.hasPrefix("FAIL"), "--force-branch requires --delete-branch")
        }
        var forcedOnly = deletion
        forcedOnly.forceBranch = true
        do {
            _ = try forcedOnly.branchRemoval
            throw WorkspaceError(message: "FAIL: a request forcing the branch without deleting it accepted")
        } catch let error as WorkspaceError {
            try require(!error.message.hasPrefix("FAIL"), "The bridge refuses to force a branch deletion that wasn't asked for")
        }
        do { _ = try AgentCLI.parse(["worktree", "create", "--branch", "x", "--force-branch"], environment: env); throw WorkspaceError(message: "FAIL: --force-branch accepted on creation") }
        catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL"), "--force-branch only applies to deletion") }
        do { _ = try AgentCLI.parse(["worktree", "create", "--branch", "x", "--delete-branch"], environment: env); throw WorkspaceError(message: "FAIL: --delete-branch accepted on creation") }
        catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL"), "--delete-branch only applies to deletion") }
        do { _ = try AgentCLI.parse(["worktree", "delete"], environment: env); throw WorkspaceError(message: "FAIL: implicit deletion accepted") }
        catch let error as WorkspaceError { try require(error.message.contains("--worktree UUID"), "Deletion never targets the current worktree implicitly") }
        let terminalID = UUID()
        let selfDeletion = try AgentCLI.parse(["worktree", "delete", "--worktree", worktreeID.uuidString],
                                              environment: env.merging(["HEKA_TERMINAL_ID": terminalID.uuidString]) { $1 })
        try require(selfDeletion.worktreeID == worktreeID && selfDeletion.callerTerminalID == terminalID,
                    "A terminal may delete its own worktree: the app replies before closing it")
        let inherited = try AgentCLI.parse(["terminal", "create"], environment: env, currentDirectory: "/tmp")
        try require(inherited.projectID == projectID && inherited.directory == "/tmp", "A Heka terminal keeps its context and sends its directory")
        let worktreeOnly = try AgentCLI.parse(["terminal", "create", "--worktree", explicitID.uuidString], environment: env)
        try require(worktreeOnly.projectID == nil && worktreeOnly.worktreeID == explicitID, "--worktree alone lets the app find its project")
        let foreignDeletion = try AgentCLI.parse(["worktree", "delete", "--worktree", explicitID.uuidString], environment: env)
        try require(foreignDeletion.projectID == nil, "Deleting another project's worktree ignores the terminal's project")
        let outside = try AgentCLI.parse(["terminal", "create"], environment: [:], currentDirectory: "/work/app/Sources")
        try require(outside.projectID == nil && outside.directory == "/work/app/Sources", "Outside Heka, the current directory is sent")
        let callerID = UUID(), childID = UUID()
        let callerEnv = env.merging(["HEKA_TERMINAL_ID": callerID.uuidString]) { $1 }
        let sent = try AgentCLI.parse(["terminal", "send", "--terminal", childID.uuidString, "--enter", "--", "Fix", prompt], environment: callerEnv)
        try require(sent.action == "terminal.send" && sent.terminalID == childID && sent.text == "Fix " + prompt && sent.pressesEnter == true
                    && sent.projectID == nil && sent.worktreeID == nil, "terminal send keeps the text verbatim and ignores the caller's context")
        let enterOnly = try AgentCLI.parse(["terminal", "send", "--enter", "--terminal", childID.uuidString], environment: callerEnv)
        try require(enterOnly.text == nil && enterOnly.pressesEnter == true, "--enter alone presses Return")
        let piped = try AgentCLI.parse(["terminal", "send", "--terminal", childID.uuidString, "--stdin"], environment: callerEnv)
        try require(piped.text == nil && piped.pressesEnter == nil, "--stdin leaves the text to the standard input")
        let read = try AgentCLI.parse(["terminal", "read", "--terminal", callerID.uuidString, "--lines", "200"], environment: callerEnv)
        try require(read.action == "terminal.read" && read.lines == 200 && read.responseTimeout == 120, "A terminal can read itself")
        let idle = try AgentCLI.parse(["terminal", "wait", "--terminal", childID.uuidString, "--idle", "2.5", "--timeout", "600"], environment: callerEnv)
        try require(idle.idleSeconds == 2.5 && idle.timeoutSeconds == 600 && idle.waitsForExit == nil && idle.responseTimeout == 630,
                    "terminal wait gives the CLI time to receive the reply after its own timeout")
        let exit = try AgentCLI.parse(["terminal", "wait", "--terminal", childID.uuidString, "--exit"], environment: callerEnv)
        try require(exit.waitsForExit == true && exit.responseTimeout == TerminalWait.defaultTimeout + 30, "terminal wait --exit")
        let refusedTerminalCommands: [([String], String)] = [
            (["terminal", "send", "--terminal", childID.uuidString], "Nothing to send"),
            (["terminal", "send", "--terminal", childID.uuidString, "--stdin", "--", "text"], "--stdin"),
            (["terminal", "send", "--terminal", callerID.uuidString, "--", "loop"], "current terminal"),
            (["terminal", "wait", "--terminal", callerID.uuidString], "current terminal"),
            (["terminal", "send", "--", "text"], "--terminal UUID"),
            (["terminal", "read", "--terminal", "bad"], "Invalid terminal UUID"),
            (["terminal", "read", "--terminal", childID.uuidString, "--lines", "0"], "--lines"),
            (["terminal", "read", "--terminal", childID.uuidString, "--enter"], "--enter"),
            (["terminal", "wait", "--terminal", childID.uuidString, "--idle", "3", "--exit"], "--idle"),
            (["terminal", "wait", "--terminal", childID.uuidString, "--timeout", "7200"], "--timeout"),
            (["terminal", "wait", "--terminal", childID.uuidString, "--idle", "nan"], "--idle"),
            (["terminal", "wait", "--terminal", childID.uuidString, "--lines", "5"], "--lines"),
        ]
        for (arguments, expected) in refusedTerminalCommands {
            do { _ = try AgentCLI.parse(arguments, environment: callerEnv); throw WorkspaceError(message: "FAIL: \(arguments) accepted") }
            catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL") && error.message.contains(expected), "Refuse \(arguments): \(error.message)") }
        }
        let pressed = try AgentCLI.parse(["terminal", "send", "--terminal", childID.uuidString, "--key", "down", "--key", "Ctrl-C", "--key", "enter"], environment: callerEnv)
        try require(pressed.keys == ["down", "Ctrl-C", "enter"] && pressed.text == nil, "--key is repeatable and keeps the order")
        let keys = ["down", "Ctrl-C", "enter", "shift-tab", "escape"].compactMap(TerminalKey.init(name:))
        try require(keys.map { $0.bytes(applicationCursor: false) } == [[27, 91, 66], [3], [13], [27, 91, 90], [27]]
                    && TerminalKey.down.bytes(applicationCursor: true) == [27, 79, 66], "Keys follow the terminal's cursor mode")
        try require(["ctrl-1", "ctrl-", "ctrl-ab", "f13", "ctrl-é"].allSatisfy { TerminalKey(name: $0) == nil }, "Unknown keys are refused")
        let reply = try AgentCLI.parse(["terminal", "read", "--terminal", childID.uuidString, "--reply"], environment: callerEnv)
        let history = try AgentCLI.parse(["terminal", "read", "--terminal", childID.uuidString, "--messages", "5"], environment: callerEnv)
        try require(reply.reply == true && history.messages == 5, "terminal read --reply and --messages")
        let close = try AgentCLI.parse(["terminal", "close", "--terminal", childID.uuidString, "--force"], environment: callerEnv)
        try require(close.action == "terminal.close" && close.force == true && close.terminalID == childID, "terminal close --force")
        let closeSelf = try AgentCLI.parse(["terminal", "close", "--terminal", callerID.uuidString], environment: callerEnv)
        try require(closeSelf.callerTerminalID == callerID, "A terminal may close itself")
        let refusedTerminalOptions: [([String], String)] = [
            (["terminal", "send", "--terminal", childID.uuidString, "--key", "f13"], "Unknown key"),
            (["terminal", "send", "--terminal", childID.uuidString, "--key", "up", "--enter"], "--key"),
            (["terminal", "send", "--terminal", childID.uuidString, "--key", "up", "--", "text"], "--key"),
            (["terminal", "send", "--terminal", childID.uuidString] + Array(repeating: ["--key", "up"], count: 51).flatMap { $0 }, "Too many keys"),
            (["terminal", "read", "--terminal", childID.uuidString, "--reply", "--lines", "3"], "only one"),
            (["terminal", "read", "--terminal", childID.uuidString, "--messages", "201"], "--messages"),
            (["terminal", "close", "--terminal", childID.uuidString, "--enter"], "--enter"),
        ]
        for (arguments, expected) in refusedTerminalOptions {
            do { _ = try AgentCLI.parse(arguments, environment: callerEnv); throw WorkspaceError(message: "FAIL: \(arguments) accepted") }
            catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL") && error.message.contains(expected), "Refuse \(arguments): \(error.message)") }
        }
        let forged = BridgeRequest(id: UUID(), action: "terminal.read", command: [])
        let forgedRequests: [(BridgeRequest, String)] = [
            (with(forged) { $0.messages = -1 }, "--messages"),
            (with(forged) { $0.lines = -5 }, "--lines"),
            (with(forged) { $0.lines = Int.max }, "--lines"),
            (with(forged) { $0.timeoutSeconds = -1e19 }, "--timeout"),
            (with(forged) { $0.idleSeconds = 0 }, "--idle"),
            (with(forged) { $0.keys = ["f13"] }, "Unknown key"),
            (with(forged) { $0.keys = Array(repeating: "up", count: TerminalKey.maximumCount + 1) }, "Too many keys"),
            (with(forged) { $0.waitsForExit = true; $0.idleSeconds = 3 }, "--idle"),
            (with(forged) { $0.reply = true; $0.messages = 3 }, "only one"),
        ]
        for (request, expected) in forgedRequests {
            do { try request.validate(); throw WorkspaceError(message: "FAIL: forged request \(expected) accepted") }
            catch let error as WorkspaceError { try require(!error.message.hasPrefix("FAIL") && error.message.contains(expected), "Refuse forged \(expected): \(error.message)") }
        }
        try with(forged) { $0.lines = 10; $0.timeoutSeconds = 30; $0.keys = ["up"] }.validate()
        try require(AgentCLI.withoutFinalLineBreak("hello\r\n") == "hello" && AgentCLI.withoutFinalLineBreak("hello\n") == "hello"
                    && AgentCLI.withoutFinalLineBreak("a\n\n") == "a\n" && AgentCLI.withoutFinalLineBreak("hello") == "hello",
                    "--stdin drops one final LF or CRLF")
        print("PASS terminal send, read, wait and close arguments")
        let mainID = UUID(), featureID = UUID()
        var locatedProject = Project(url: URL(fileURLWithPath: "/work/app"), terminals: [TerminalRecord(name: "Terminal")])
        locatedProject.worktrees = [
            Worktree(id: mainID, name: "main", path: "/work/app", isPrimary: true),
            Worktree(id: featureID, name: "feature", path: "/work/app/.worktrees/feature")
        ]
        let located = Workspace(projects: [locatedProject])
        try require(located.location(containing: "/work/app/Sources")?.worktreeID == mainID, "A subfolder belongs to its worktree")
        try require(located.location(containing: "/work/app/.worktrees/feature/src")?.worktreeID == featureID, "The deepest worktree wins")
        try require(located.location(containing: "/work/application") == nil, "Sibling folders with a common prefix are not matched")
        let registry = root.appendingPathComponent("Instances")
        try FileManager.default.createDirectory(at: registry, withIntermediateDirectories: true)
        try require(AgentCLI.runningInstance(in: registry) == nil, "No registered instance means Heka is closed")
        try Data().write(to: registry.appendingPathComponent("1.sb-pending"))
        try require(AgentCLI.runningInstance(in: registry) == nil, "An atomic write in progress is not an instance")
        try require(FileManager.default.fileExists(atPath: registry.appendingPathComponent("1.sb-pending").path), "An atomic write in progress is left alone")
        let deadInstance = registry.appendingPathComponent("999999")
        try FileManager.default.createDirectory(at: deadInstance.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try Data().write(to: registry.appendingPathComponent("999998"))
        try require(AgentCLI.runningInstance(in: registry) == nil, "A crashed instance is ignored")
        try require(!FileManager.default.fileExists(atPath: deadInstance.path), "A crashed instance's mailbox is removed")
        try require(!FileManager.default.fileExists(atPath: registry.appendingPathComponent("999998").path), "A former registration of a crashed instance is removed")
        let liveInstance = registry.appendingPathComponent(String(ProcessInfo.processInfo.processIdentifier))
        try "/legacy".write(to: liveInstance, atomically: true, encoding: .utf8)
        try require(AgentCLI.runningInstance(in: registry) == nil, "A running instance's former registration file is not a mailbox")
        try FileManager.default.removeItem(at: liveInstance)
        try FileManager.default.createDirectory(at: liveInstance, withIntermediateDirectories: true)
        try require(AgentCLI.runningInstance(in: registry)?.standardizedFileURL.path == liveInstance.standardizedFileURL.path, "A running instance is found")
        print("PASS CLI context, argument boundaries, validation")

        let mailbox = root.appendingPathComponent("mailbox")
        try fm.createDirectory(at: mailbox, withIntermediateDirectories: true)
        let valid = mailbox.appendingPathComponent("valid.request")
        try JSONEncoder().encode(request).write(to: valid)
        let decoded = try await BridgeMailbox.request(at: valid)
        try require(decoded.id == request.id, "A regular request file is decoded")
        let linked = mailbox.appendingPathComponent("linked.request")
        try fm.createSymbolicLink(at: linked, withDestinationURL: valid)
        let fifo = mailbox.appendingPathComponent("fifo.request")
        try require(mkfifo(fifo.path, 0o600) == 0, "Create FIFO fixture")
        let oversized = mailbox.appendingPathComponent("oversized.request")
        try Data(repeating: 0x20, count: BridgeMailbox.Envelope.request.limit + 1).write(to: oversized)
        for hostile in [linked, fifo, oversized] {
            do { _ = try await BridgeMailbox.request(at: hostile); throw WorkspaceError(message: "FAIL: hostile request \(hostile.lastPathComponent) accepted") }
            catch let error as WorkspaceError where error.message.hasPrefix("FAIL") { throw error }
            catch {}
        }
        print("PASS bridge mailbox rejects symlinks, FIFOs and oversized requests without blocking")

        try await agentProcessTests(root: root)
        try terminalLayoutTests()
        try homeAbbreviationTests()
        try toonTests()

        let repository = importRoot.appendingPathComponent("API")
        _ = try await GitService.run(["init", "-b", "main"], at: repository.path)
        _ = try await GitService.run(["-c", "user.name=Heka Tests", "-c", "user.email=tests@example.invalid", "commit", "--allow-empty", "-m", "Fixture"], at: repository.path)
        try await repositoryCloneTests(root: root, repository: repository)
        try await gitEnvironmentTests(root: root)
        let gitProject = Project(url: repository, terminals: [TerminalRecord(name: "Terminal")])
        let worktree = try await GitService.createWorktree(project: gitProject, branch: "feature/agent-tests", root: root)
        let branch = try await GitService.run(["branch", "--show-current"], at: worktree.path)
        try require(branch == "feature/agent-tests", "New worktree has requested branch")
        let original = try await GitService.run(["branch", "--show-current"], at: repository.path)
        try require(original == "main", "Original checkout unchanged")
        let discovered = try await GitService.existingWorktrees(project: gitProject)
        try require(discovered.contains(where: { $0.path == worktree.path && $0.name == branch }), "Discover existing worktrees and preserve branch name")
        try require(discovered.allSatisfy(\.terminals.isEmpty), "Discovered worktrees come without a terminal")
        do {
            _ = try await GitService.createWorktree(project: gitProject, branch: "feature/agent-tests", root: root)
            throw WorkspaceError(message: "FAIL: branch used by another worktree accepted")
        } catch let error as WorkspaceError {
            try require(error.message.contains("already used"), "Branch used by another worktree rejected")
        }
        let finalWorktrees = try await GitService.existingWorktrees(project: gitProject)
        try require(finalWorktrees.count == discovered.count, "Failed operation doesn't create an extra worktree")
        _ = try await GitService.run(["branch", "existing/feature"], at: repository.path)
        let available = try await GitService.availableBranches(project: gitProject)
        try require(available == [BranchSuggestion(name: "existing/feature", origin: .local)], "Suggest free local branches, not checked-out ones")
        let parsed = GitService.branchSuggestions(from: """
        refs/heads/main\t/projects/API
        refs/heads/fix/login\t
        refs/remotes/origin/HEAD\t
        refs/remotes/origin/main\t
        refs/remotes/origin/fix/login\t
        refs/remotes/upstream/feature/review\t
        refs/remotes/origin/feature/review\t
        refs/remotes/gh/team/release\t
        """, remotes: ["origin", "gh", "gh/team", "upstream"])
        try require(parsed == [BranchSuggestion(name: "fix/login", origin: .local),
                               BranchSuggestion(name: "feature/review", origin: .remote("upstream")),
                               BranchSuggestion(name: "release", origin: .remote("gh/team"))],
                    "Remote branches are suggested once, without their remote prefix, even when the remote name has a slash")
        try require(BranchSuggestion(name: "feature/review", origin: .local).matches("REVIEW")
                    && !BranchSuggestion(name: "feature/review", origin: .local).matches("feature/review"),
                    "Suggestions match case-insensitively and hide once typed in full")
        let reused = try await GitService.createWorktree(project: gitProject, branch: "existing/feature", root: root)
        let reusedBranch = try await GitService.run(["branch", "--show-current"], at: reused.path)
        try require(reusedBranch == "existing/feature" && reused.name == "existing/feature", "Existing branch is checked out in the new worktree")
        let mainBranch = try await GitService.run(["branch", "--show-current"], at: repository.path)
        try require(mainBranch == "main", "Original checkout unchanged when reusing a branch")
        try Data("draft".utf8).write(to: URL(fileURLWithPath: reused.path).appendingPathComponent("uncommitted.txt"))
        try await GitService.removeWorktree(project: gitProject, path: reused.path)
        try require(!fm.fileExists(atPath: reused.path), "Deleting a worktree removes its folder, even with uncommitted files")
        let keptBranch = try await GitService.run(["branch", "--list", "existing/feature"], at: repository.path)
        try require(!keptBranch.isEmpty, "Deleting a worktree keeps its branch")
        try await branchDeletionTests(project: gitProject, root: root)
        let afterDeletion = try await GitService.existingWorktrees(project: gitProject)
        try require(afterDeletion.count == discovered.count, "Deleted worktree is no longer registered")
        do {
            try await GitService.removeWorktree(project: gitProject, path: repository.path)
            throw WorkspaceError(message: "FAIL: primary checkout deleted")
        } catch let error as WorkspaceError {
            try require(error.message.contains("main folder"), "The primary checkout cannot be deleted")
        }
        do {
            _ = try await GitService.createWorktree(project: gitProject, branch: "--force", root: root)
            throw WorkspaceError(message: "FAIL: option injection accepted")
        } catch let error as WorkspaceError {
            try require(!error.message.hasPrefix("FAIL"), "Invalid branch rejected")
        }
        let upstream = root.appendingPathComponent("Upstream")
        try fm.createDirectory(at: upstream, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-b", "main"], at: upstream.path)
        _ = try await GitService.run(["-c", "user.name=Heka Tests", "-c", "user.email=tests@example.invalid", "commit", "--allow-empty", "-m", "Upstream"], at: upstream.path)
        _ = try await GitService.run(["branch", "shared/topic"], at: upstream.path)
        for remote in ["mirror", "gh/team"] {
            _ = try await GitService.run(["remote", "add", remote, upstream.path], at: repository.path)
        }
        try await GitService.fetchRemotes(project: gitProject)
        let remoteBranches = try await GitService.availableBranches(project: gitProject)
        try require(remoteBranches.filter { $0.name == "shared/topic" }.count == 1, "A branch present on two remotes is suggested once")
        let tracked = try await GitService.createWorktree(project: gitProject, branch: "shared/topic", remote: "gh/team", root: root)
        let upstreamBranch = try await GitService.run(["rev-parse", "--abbrev-ref", "@{upstream}"], at: tracked.path)
        try require(upstreamBranch == "gh/team/shared/topic", "A remote branch shared by several remotes tracks the chosen remote")
        try await GitService.removeWorktree(project: gitProject, path: tracked.path)
        let unrelated = try await GitService.createWorktree(project: gitProject, branch: "topic", root: root)
        let unrelatedBranch = try await GitService.run(["branch", "--show-current"], at: unrelated.path)
        try require(unrelatedBranch == "topic", "A new branch is created even when a remote branch ends with the same name")
        try await GitService.removeWorktree(project: gitProject, path: unrelated.path)
        _ = try await GitService.run(["branch", "-D", "topic"], at: repository.path)
        for remote in ["mirror", "gh/team"] {
            _ = try await GitService.run(["remote", "remove", remote], at: repository.path)
        }
        _ = try await GitService.run(["branch", "-D", "shared/topic"], at: repository.path)
        var renamed = gitProject
        renamed.name = "../Client / API"
        let contained = try await GitService.createWorktree(project: renamed, branch: "contained", root: root)
        try require(URL(fileURLWithPath: contained.path).lastPathComponent == "Client - API-contained"
                        && URL(fileURLWithPath: contained.path).deletingLastPathComponent().resolvingSymlinksInPath() == root.resolvingSymlinksInPath(),
                    "A project name with slashes or dots stays one folder inside the worktrees folder")
        try fm.removeItem(atPath: contained.path)
        let afterManualDeletion = try await GitService.existingWorktrees(project: gitProject)
        try require(!afterManualDeletion.contains { $0.path == contained.path }, "A worktree whose folder was deleted by hand is not imported")
        try await GitService.removeWorktree(project: gitProject, path: contained.path)
        _ = try await GitService.run(["branch", "-D", "contained"], at: repository.path)
        try require(GitService.worktreeEntries(in: "worktree /a\0branch refs/heads/x\0prunable gitdir file points to non-existent location\0\0worktree /b\0\0")
                        == [GitWorktreeEntry(path: "/a", branch: "x", isPrunable: true), GitWorktreeEntry(path: "/b")],
                    "Prunable worktrees are recognized")
        print("PASS Git worktree creation, discovery, isolation and failures")

        try require(GitRepository.containing(repository.path)?.branch.name == "main", "Read main branch")
        try require(GitRepository.containing(worktree.path)?.branch.name == "feature/agent-tests", "Read worktree gitfile and commondir")
        let source = repository.appendingPathComponent("Sources")
        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try require(GitRepository.containing(source.path)?.branch.name == "main", "Nested cwd inherits repository branch")
        _ = try await GitService.run(["switch", "-c", "feature/live-switch"], at: repository.path)
        try require(GitRepository.containing(repository.path)?.branch.name == "feature/live-switch", "Detect branch change")
        _ = try await GitService.run(["checkout", "--detach"], at: repository.path)
        let detached = GitRepository.containing(repository.path)?.branch
        try require(detached?.isDetached == true && detached?.name.count == 7, "Detached HEAD is identified honestly")
        _ = try await GitService.run(["switch", "main"], at: repository.path)
        let unborn = importRoot.appendingPathComponent("Frontend")
        _ = try await GitService.run(["init", "-b", "develop"], at: unborn.path)
        try require(GitRepository.containing(unborn.path)?.branch.name == "develop", "Unborn branch before first commit")
        try require(GitRepository.containing(importRoot.path) == nil, "No badge outside a repository")
        let main = GitRepository.containing(repository.path)
        try require(GitRepository.containing(worktree.path)?.divergentBranch(from: main) == GitBranch(name: "feature/agent-tests")
                        && GitRepository.containing(source.path)?.divergentBranch(from: main) == nil
                        && GitRepository.containing(unborn.path)?.divergentBranch(from: main) == nil,
                    "Only another worktree of the same repository diverges from a worktree's branch")
        print("PASS branch metadata, nested cwd, live switch, detached and unborn HEAD")

        let nested = importRoot.appendingPathComponent("Clients/Mobile")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-b", "main"], at: nested.path)
        let invalid = importRoot.appendingPathComponent("Not a repo/.git")
        try fm.createDirectory(at: invalid, withIntermediateDirectories: true)
        let vendored = repository.appendingPathComponent("Vendor/Embedded")
        try fm.createDirectory(at: vendored, withIntermediateDirectories: true)
        _ = try await GitService.run(["init"], at: vendored.path)
        let alias = importRoot.appendingPathComponent("API alias")
        try fm.createSymbolicLink(at: alias, withDestinationURL: repository)
        try fm.createSymbolicLink(at: importRoot.appendingPathComponent("loop"), withDestinationURL: importRoot)
        let submodule = repository.appendingPathComponent("Modules/Shared")
        try fm.createDirectory(at: submodule.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: repository.appendingPathComponent(".git/modules"), withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q", "--separate-git-dir", repository.appendingPathComponent(".git/modules/Shared").path, submodule.path], at: repository.path)
        let buildOutput = repository.appendingPathComponent("target/checkout")
        try fm.createDirectory(at: buildOutput, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q"], at: buildOutput.path)
        let nestedWorktree = repository.appendingPathComponent("Checkouts/review")
        _ = try await GitService.run(["worktree", "add", "-q", "-b", "nested/review", nestedWorktree.path], at: repository.path)
        let repositories = try await RepositoryDiscovery.repositories(in: importRoot)
        _ = try await GitService.run(["worktree", "remove", "--force", nestedWorktree.path], at: repository.path)
        _ = try await GitService.run(["branch", "-D", "nested/review"], at: repository.path)
        try require(Set(repositories.map(\.path)) == Set([repository, unborn, nested, vendored].map(WorkspacePath.canonical)),
                    "Discover nested repositories but skip submodules, nested worktrees and build output, deduplicate symlinks and skip loops")
        let plan = RepositoryImport(source: importRoot, discovery: RepositoryDiscoveryResult(repositories: repositories, skippedDirectories: []), target: nil)
        let rootPath = WorkspacePath.canonical(importRoot)
        let repositoryPath = WorkspacePath.canonical(repository)
        let vendoredPath = WorkspacePath.canonical(vendored)
        let apiNode = plan.tree.children?.first { $0.path == repositoryPath }
        try require(plan.tree.path == rootPath && plan.tree.repositoryPaths.count == 4, "Import tree keeps every repository")
        try require(apiNode?.children?.map(\.id) == ["repository:\(repositoryPath)", "folder:\(repositoryPath)/Vendor"],
                    "A repository containing repositories becomes a folder holding itself and its nested hierarchy")
        try require(apiNode?.children?.last?.children?.map(\.path) == [vendoredPath], "Intermediate directories become folders")
        try require(apiNode?.keeping([repositoryPath]) == .repository(path: repositoryPath, name: repository.lastPathComponent),
                    "A repository folder without selected nested repositories collapses back to the repository")
        try require(plan.tree.keeping([]) == nil && plan.preview(flattened: true).children?.count == 4, "Empty selection imports nothing and flat preview lists every repository")
        let relative = importRoot.appendingPathComponent("Relative gitfile")
        try fm.createDirectory(at: relative, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-b", "relative", "--separate-git-dir", importRoot.appendingPathComponent(".relative-metadata").path], at: relative.path)
        try "gitdir: ../.relative-metadata\n".write(to: relative.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        try require(GitRepository.containing(relative.path)?.branch.name == "relative", "Relative gitfile")
        let containerAlias = root.appendingPathComponent("Studio alias")
        try fm.createSymbolicLink(at: containerAlias, withDestinationURL: importRoot)
        let fromAlias = try await RepositoryDiscovery.repositories(in: containerAlias)
        let fromOriginal = try await RepositoryDiscovery.repositories(in: importRoot)
        try require(fromAlias.map(\.path) == fromOriginal.map(\.path), "A selected symlink to a container imports its repositories")
        if geteuid() != 0 {
            let unreadable = importRoot.appendingPathComponent("Private folder")
            try fm.createDirectory(at: unreadable, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: unreadable.path) }
            let partial = try await RepositoryDiscovery.scan(in: importRoot)
            try require(partial.repositories.map(\.path) == fromOriginal.map(\.path), "Unreadable sibling must not discard accessible repositories")
            try require(partial.skippedDirectories.contains(WorkspacePath.canonical(unreadable)), "Report skipped directories")
            do {
                _ = try await RepositoryDiscovery.scan(in: unreadable)
                throw WorkspaceError(message: "FAIL: unreadable root should throw")
            } catch is CocoaError {}
        }
        let oldFolder = try JSONDecoder().decode(ProjectFolder.self, from: Data("{\"id\":\"\(UUID().uuidString)\",\"name\":\"Existing\"}".utf8))
        try require(oldFolder.sourcePath == nil && oldFolder.parentID == nil && oldFolder.appearance == SidebarAppearance(kind: .folder), "Old virtual folders decode without sourcePath, parent or appearance")
        try require(TerminalProcessDirectory.read(pid: getpid()) != nil, "Read native process cwd")
        print("PASS recursive repository import, gitfiles, symlink deduplication and backward compatibility")
        try await InspectorTests.run(root: root, repository: repository, unborn: unborn)
        try await ReviewTests.run(root: root)
        try await WorkItemTests.run()
        try await GitHubAPITests.run(root: root)
        try await ReviewFeedbackTests.run()
        try await RegressionTests.run(root: root)
        try await RefreshTests.run(root: root)
        try await UsageTests.run()
        try await AccountTests.run()
        try SettingsTests.run()
        try ContainerCLITests.run()
        try ShortcutTests.run()
        try JumpTests.run()
        try await AppUpdateTests.run()
        try AgentAttentionTests.run()
        print("All core tests passed.")
    }

    static func branchDeletionTests(project: Project, root: URL) async throws {
        try require(WorktreeBranch(GitBranch(name: "feature"), defaultBranches: ["main"], checkedOutElsewhere: ["main"]) == .deletable("feature"),
                    "A named branch that is not the main one is deletable")
        try require(WorktreeBranch(GitBranch(name: "main"), defaultBranches: ["main"], checkedOutElsewhere: []) == .protected("main", .defaultBranch),
                    "The default branch is protected")
        try require(WorktreeBranch(GitBranch(name: "shared"), defaultBranches: [], checkedOutElsewhere: ["shared"]) == .protected("shared", .checkedOutElsewhere),
                    "A branch checked out in another worktree is protected")
        try require(WorktreeBranch(GitBranch(name: "abc1234", isDetached: true), defaultBranches: [], checkedOutElsewhere: []) == .none
                        && WorktreeBranch(nil, defaultBranches: [], checkedOutElsewhere: []) == .none, "A detached HEAD has no branch to delete")
        try require(BranchDeletion.forced("x").arguments == ["branch", "-D", "--", "x"]
                        && BranchDeletion.unchanged("x", tip: "abc").arguments == ["update-ref", "-d", "refs/heads/x", "abc"]
                        && BranchRemoval.merged(confirmed: "x").confirmedBranch == "x" && BranchRemoval.force.confirmedBranch == nil,
                    "A merged branch is deleted only if it still points to the checked commit; a forced one unconditionally")
        try require(GitService.listedTip(of: "refs/heads/a", in: "refs/heads/a/b\t111\nrefs/heads/a\t222\n") == "222"
                        && GitService.listedTip(of: "refs/heads/a", in: "refs/heads/a/b\t111") == nil,
                    "The checked tip is the one of the exact branch, not of a branch under it")
        let deletedReply = BridgeResponse(deleting: Worktree(name: "w", path: "/w"), of: UUID(), cleanup: .kept("x", reason: "Moved."))
        try require(deletedReply.ok && deletedReply.removed == true && deletedReply.branch == "x" && deletedReply.branchDeleted == false
                        && deletedReply.message?.hasSuffix("Moved.") == true
                        && BridgeResponse(deleting: Worktree(name: "w", path: "/w"), of: UUID(), cleanup: .deleted("x")).message == nil,
                    "A deleted worktree is reported as removed even when its branch is kept")
        try require(BranchCleanup.deleted("x").isDeleted && BranchCleanup.kept("x", reason: "r").failure != nil
                        && BranchCleanup.untouched.notice != nil && BranchCleanup.deleted("x").failure == nil
                        && BranchCleanup.notRequested.notice == nil && BranchCleanup.notRequested.failure == nil && BranchCleanup.notRequested.reportedDeletion == nil
                        && BranchCleanup.untouched.reportedDeletion == false, "Branch cleanup reporting")
        let switched = WorktreeBranch.deletable("other").cleanup(confirming: "x")
        try require(WorktreeBranch.deletable("x").cleanup(confirming: "x") == nil && WorktreeBranch.unreadable.cleanup(confirming: "x") == .unchecked
                        && switched?.branch == "x" && switched?.failure?.hasSuffix("The worktree had left the branch “x” since you confirmed.") == true
                        && WorktreeBranch.none.cleanup(confirming: "x") == switched
                        && WorktreeBranch.protected("x", .checkedOutElsewhere).cleanup(confirming: "x")
                            == .kept("x", reason: "The branch “x” is checked out in another worktree.")
                        && WorktreeBranch.protected("main", .defaultBranch).refusal == "The branch “main” is the repository’s main branch. Nothing was removed.",
                    "Only the confirmed branch is deleted, and a protected branch is kept or refused with the same reason")

        let shared = root.appendingPathComponent("cleanup-shared-main")
        _ = try await GitService.run(["worktree", "add", "-q", "-f", shared.path, "main"], at: project.path)
        let sharedBranch = await GitBranchProtection.report(at: shared.path, in: project.path).branch
        try require(sharedBranch == .protected("main", .defaultBranch),
                    "The branch of the project's main folder is never deletable from another worktree")
        try await GitService.removeWorktree(project: project, path: shared.path)
        let merged = try await GitService.createWorktree(project: project, branch: "cleanup/merged", root: root)
        let mergedBranch = await GitBranchProtection.report(at: merged.path, in: project.path).branch
        try require(mergedBranch == .deletable("cleanup/merged"), "A merged worktree branch is deletable")
        _ = try await GitService.run(["update-ref", "refs/remotes/origin/cleanup/merged", "HEAD"], at: project.path)
        _ = try await GitService.run(["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/cleanup/merged"], at: project.path)
        let remoteDefaultBranch = await GitBranchProtection.report(at: merged.path, in: project.path).branch
        try require(remoteDefaultBranch == .protected("cleanup/merged", .defaultBranch), "The branch a remote HEAD points to is the default branch")
        _ = try await GitService.run(["symbolic-ref", "--delete", "refs/remotes/origin/HEAD"], at: project.path)
        _ = try await GitService.run(["update-ref", "-d", "refs/remotes/origin/cleanup/merged"], at: project.path)
        try await GitService.removeWorktree(project: project, path: merged.path)
        _ = try await GitService.run(["config", "branch.cleanup/merged.remote", "origin"], at: project.path)
        try await deleteBranch("cleanup/merged", .merged(confirmed: nil), project: project)
        let mergedLeft = try await GitService.run(["branch", "--list", "cleanup/merged"], at: project.path)
        let mergedConfiguration = try? await GitService.run(["config", "--get", "branch.cleanup/merged.remote"], at: project.path)
        try require(mergedLeft.isEmpty && mergedConfiguration == nil, "A merged branch is deleted with its worktree and its configuration")

        let moving = try await GitService.createWorktree(project: project, branch: "cleanup/moving", root: root)
        let checked = try await GitService.deletion(of: "cleanup/moving", .merged(confirmed: nil), mergeCandidates: ["refs/heads/main"], at: project.path)
        try await commit("Work after the check", at: moving.path)
        try await GitService.removeWorktree(project: project, path: moving.path)
        do {
            try await GitService.deleteBranch(checked!, at: project.path)
            throw WorkspaceError(message: "FAIL: branch deleted after it moved")
        } catch let error as WorkspaceError {
            try require(error.message == "The branch “cleanup/moving” changed after it was checked.", "A branch that moved after its check is refused")
        }
        let movingLeft = try await GitService.run(["branch", "--list", "cleanup/moving"], at: project.path)
        try require(!movingLeft.isEmpty, "A commit made between the merge check and the deletion keeps the branch")
        _ = try await GitService.run(["branch", "-D", "cleanup/moving"], at: project.path)
        try await GitService.deleteBranch(checked!, at: project.path)
        print("PASS a branch deleted by someone else after its check counts as deleted")

        let interrupted = try await GitService.createWorktree(project: project, branch: "cleanup/interrupted", root: root)
        let interruptedCheck = try await GitService.deletion(of: "cleanup/interrupted", .merged(confirmed: nil), mergeCandidates: ["refs/heads/main"], at: project.path)
        try await GitService.removeWorktree(project: project, path: interrupted.path)
        _ = try await GitService.run(["config", "branch.cleanup/interrupted.remote", "origin"], at: project.path)
        let cancelledDeletion = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await GitService.deleteBranch(interruptedCheck!, at: project.path)
        }
        let cancelledResult: Void? = try? await cancelledDeletion.value
        let interruptedLeft = try await GitService.run(["branch", "--list", "cleanup/interrupted"], at: project.path)
        let interruptedConfiguration = try await GitService.run(["config", "--get", "branch.cleanup/interrupted.remote"], at: project.path)
        try require(cancelledResult == nil && !interruptedLeft.isEmpty && interruptedConfiguration == "origin",
                    "A deletion whose branch lookup fails keeps the branch and its configuration and reports the failure")
        _ = try await GitService.run(["branch", "-D", "cleanup/interrupted"], at: project.path)

        let leaving = try await GitService.createWorktree(project: project, branch: "cleanup/elsewhere", root: root)
        let leavingCheck = try await GitService.deletion(of: "cleanup/elsewhere", .merged(confirmed: nil), mergeCandidates: ["refs/heads/main"], at: project.path)
        try await GitService.removeWorktree(project: project, path: leaving.path)
        let elsewhere = root.appendingPathComponent("cleanup-elsewhere-again")
        _ = try await GitService.run(["worktree", "add", "-q", elsewhere.path, "cleanup/elsewhere"], at: project.path)
        do {
            try await GitService.deleteBranch(leavingCheck!, at: project.path)
            throw WorkspaceError(message: "FAIL: branch deleted while checked out elsewhere")
        } catch let error as WorkspaceError {
            try require(error.message == "The branch “cleanup/elsewhere” is checked out in another worktree.",
                        "A branch checked out in another worktree after the check is refused")
        }
        let elsewhereLeft = try await GitService.run(["branch", "--list", "cleanup/elsewhere"], at: project.path)
        try require(!elsewhereLeft.isEmpty, "A branch checked out elsewhere between the check and the deletion is kept")
        try await GitService.removeWorktree(project: project, path: elsewhere.path)
        _ = try await GitService.run(["branch", "-D", "cleanup/elsewhere"], at: project.path)

        let relative = URL(fileURLWithPath: WorkspacePath.canonical(root)).appendingPathComponent("cleanup-relative")
        _ = try await GitService.run(["-c", "worktree.useRelativePaths=true", "worktree", "add", "-q", "-b", "cleanup/relative", relative.path], at: project.path)
        try FileManager.default.removeItem(at: relative)
        let relativeBranch = await GitBranchProtection.report(at: relative.path, in: project.path).branch
        try require(relativeBranch == .deletable("cleanup/relative"), "A registration with a relative link finds its removed worktree")
        try await GitService.removeWorktree(project: project, path: relative.path)
        _ = try await GitService.run(["branch", "-D", "cleanup/relative"], at: project.path)

        let canonicalRoot = URL(fileURLWithPath: WorkspacePath.canonical(root))
        let symlinkedMain = canonicalRoot.appendingPathComponent("cleanup-linked-main")
        let symlinkedStorage = canonicalRoot.appendingPathComponent("cleanup-storage/linked-main.git")
        let symlinkedScan = canonicalRoot.appendingPathComponent("cleanup-linked-worktrees")
        try FileManager.default.createDirectory(at: symlinkedMain, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: symlinkedStorage.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q", "-b", "main"], at: symlinkedMain.path)
        try await commit("Initial", at: symlinkedMain.path)
        try FileManager.default.moveItem(at: symlinkedMain.appendingPathComponent(".git"), to: symlinkedStorage)
        try FileManager.default.createSymbolicLink(at: symlinkedMain.appendingPathComponent(".git"), withDestinationURL: symlinkedStorage)
        let symlinkedWorktree = symlinkedScan.appendingPathComponent("feature")
        _ = try await GitService.run(["worktree", "add", "-q", "-b", "feature", symlinkedWorktree.path], at: symlinkedMain.path)
        _ = try await GitService.run(["config", "--unset", "core.bare"], at: symlinkedMain.path)
        let symlinkedFound = await WorktreeFolder.scan([symlinkedScan], repositories: [symlinkedMain.path])
        let symlinkedMainCheckedOut = await GitBranchProtection.isCheckedOut("main", inRepositoryAt: symlinkedWorktree.path)
        try require(symlinkedFound.map(\.repositoryPath) == [symlinkedMain.path] && symlinkedMainCheckedOut,
                    "A main folder whose .git is a symlink keeps its worktrees and its checked out branch")
        let separatedMain = canonicalRoot.appendingPathComponent("cleanup-separated-main")
        let separatedStorage = canonicalRoot.appendingPathComponent("cleanup-storage/separated-main")
        let separatedScan = canonicalRoot.appendingPathComponent("cleanup-separated-worktrees")
        try FileManager.default.createDirectory(at: separatedMain, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q", "-b", "main", "--separate-git-dir", separatedStorage.path], at: separatedMain.path)
        try await commit("Initial", at: separatedMain.path)
        _ = try await GitService.run(["worktree", "add", "-q", "-b", "separated", separatedScan.appendingPathComponent("feature").path], at: separatedMain.path)
        _ = try await GitService.run(["config", "core.worktree", separatedMain.path], at: separatedMain.path)
        let separatedConfig = separatedStorage.appendingPathComponent("config")
        let separatedText = try String(contentsOf: separatedConfig, encoding: .utf8)
        try separatedText.replacingOccurrences(of: "[core]", with: "[core] # main folder\n")
            .replacingOccurrences(of: "worktree = \(separatedMain.path)", with: "worktree = \(separatedMain.path) # set by init")
            .write(to: separatedConfig, atomically: true, encoding: .utf8)
        let separatedFound = await WorktreeFolder.scan([separatedScan], repositories: [])
        try require(separatedFound.map(\.repositoryPath) == [separatedMain.path],
                    "A worktree of a repository with a separate Git folder finds its main folder from Git's own reading of core.worktree")

        let unmerged = try await GitService.createWorktree(project: project, branch: "cleanup/unmerged", root: root)
        _ = try await GitService.run(["-c", "user.name=Heka Tests", "-c", "user.email=tests@example.invalid", "commit", "--allow-empty", "-m", "Work"], at: unmerged.path)
        try await GitService.removeWorktree(project: project, path: unmerged.path)
        do {
            try await deleteBranch("cleanup/unmerged", .merged(confirmed: nil), project: project)
            throw WorkspaceError(message: "FAIL: unmerged branch deleted")
        } catch let error as UnmergedBranchError {
            try require(error.hasMainBranch && error.localizedDescription == "The branch “cleanup/unmerged” isn’t merged into the main branch. Nothing was removed.",
                        "An unmerged branch is refused with a clear message")
        }
        let unmergedLeft = try await GitService.run(["branch", "--list", "cleanup/unmerged"], at: project.path)
        try require(!unmergedLeft.isEmpty, "An unmerged branch is kept")
        try await deleteBranch("cleanup/unmerged", .force, project: project)
        let forcedLeft = try await GitService.run(["branch", "--list", "cleanup/unmerged"], at: project.path)
        try require(forcedLeft.isEmpty, "Forcing deletes an unmerged branch")

        let detached = try await GitService.createWorktree(project: project, branch: "cleanup/detached", root: root)
        _ = try await GitService.run(["checkout", "--detach"], at: detached.path)
        let detachedBranch = await GitBranchProtection.report(at: detached.path, in: project.path).branch
        try require(detachedBranch == WorktreeBranch.none, "A detached worktree has no branch to delete")
        let missingBranch = await GitBranchProtection.report(at: root.appendingPathComponent("cleanup-missing").path, in: project.path).branch
        try require(missingBranch == .unreadable && missingBranch.deletableName == nil && missingBranch.refusal != nil,
                    "A branch that can't be checked is never deleted, and the deletion stops before removing anything")
        let gone = try await GitService.createWorktree(project: project, branch: "cleanup/gone", root: root)
        try FileManager.default.removeItem(atPath: gone.path)
        let goneBranch = await GitBranchProtection.report(at: gone.path, in: project.path).branch
        try require(goneBranch == .deletable("cleanup/gone"), "A worktree whose folder was removed still knows its branch from its registration")
        try await GitService.removeWorktree(project: project, path: gone.path)
        try await deleteBranch("cleanup/gone", .merged(confirmed: nil), project: project)
        try await GitService.removeWorktree(project: project, path: detached.path)
        _ = try await GitService.run(["branch", "-D", "cleanup/detached"], at: project.path)

        let local = root.appendingPathComponent("cleanup-local-only")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q", "-b", "main"], at: local.path)
        _ = try await GitService.run(["-c", "user.name=Heka Tests", "-c", "user.email=tests@example.invalid", "commit", "-q", "--allow-empty", "-m", "Initial"], at: local.path)
        _ = try await GitService.run(["checkout", "-q", "-b", "feature"], at: local.path)
        _ = try await GitService.run(["pack-refs", "--all"], at: local.path)
        let localProject = Project(url: local, terminals: [TerminalRecord(name: "Terminal")])
        let linkedMain = root.appendingPathComponent("cleanup-local-main")
        _ = try await GitService.run(["worktree", "add", "-q", linkedMain.path, "main"], at: local.path)
        let linkedMainBranch = await GitBranchProtection.report(at: linkedMain.path, in: local.path).branch
        try require(linkedMainBranch == .protected("main", .defaultBranch), "main is the default branch of a local-only repository with packed refs")
        let linkedFeature = root.appendingPathComponent("cleanup-local-feature")
        _ = try await GitService.run(["worktree", "add", "-q", "-f", linkedFeature.path, "feature"], at: local.path)
        let linkedFeatureBranch = await GitBranchProtection.report(at: linkedFeature.path, in: local.path).branch
        try require(linkedFeatureBranch == .protected("feature", .checkedOutElsewhere), "The branch of the primary folder is protected")
        let topic = try await GitService.createWorktree(project: localProject, branch: "topic", root: root)
        let topicBranch = await GitBranchProtection.report(at: topic.path, in: local.path).branch
        try require(topicBranch == .deletable("topic"), "Git reports a topic branch as deletable")
        _ = try await GitService.run(["checkout", "-q", "--detach"], at: topic.path)
        let detachedTopic = await GitBranchProtection.report(at: topic.path, in: local.path).branch
        try require(detachedTopic == WorktreeBranch.none, "Git reports no branch for a detached worktree")
        let identity = ["-c", "user.name=Heka Tests", "-c", "user.email=tests@example.invalid"]
        let rebasing = root.appendingPathComponent("cleanup-rebasing")
        _ = try await GitService.run(["worktree", "add", "-q", "-b", "rebasing", rebasing.path, "main"], at: local.path)
        _ = try await GitService.run(identity + ["commit", "-q", "--allow-empty", "-m", "Rebased"], at: rebasing.path)
        _ = try? await GitService.run(identity + ["rebase", "--force-rebase", "--exec", "false", "main"], at: rebasing.path)
        let sharedRebasing = root.appendingPathComponent("cleanup-rebasing-shared")
        _ = try await GitService.run(["worktree", "add", "-q", "-f", sharedRebasing.path, "rebasing"], at: local.path)
        let rebasingBranch = await GitBranchProtection.report(at: sharedRebasing.path, in: local.path).branch
        let rebasingCheckedOut = await GitBranchProtection.isCheckedOut("rebasing", inRepositoryAt: local.path)
        try require(GitRepository.containing(rebasing.path)?.branch.isDetached == true && rebasingCheckedOut
                        && rebasingBranch == .protected("rebasing", .checkedOutElsewhere),
                    "A branch being rebased in another worktree stays protected")
        let bisecting = root.appendingPathComponent("cleanup-bisecting")
        _ = try await GitService.run(["worktree", "add", "-q", "-b", "bisected", bisecting.path, "main"], at: local.path)
        _ = try await GitService.run(["bisect", "start"], at: bisecting.path)
        _ = try await GitService.run(["checkout", "-q", "--detach"], at: bisecting.path)
        let bisectedCheckedOut = await GitBranchProtection.isCheckedOut("bisected", inRepositoryAt: local.path)
        try require(bisectedCheckedOut, "A branch being bisected in another worktree stays protected")
        let commentedBare = root.appendingPathComponent("cleanup-commented-bare.git")
        _ = try await GitService.run(["clone", "-q", "--bare", "-b", "main", local.path, commentedBare.path], at: root.path)
        let commentedConfig = commentedBare.appendingPathComponent("config")
        let commentedText = try String(contentsOf: commentedConfig, encoding: .utf8)
        try require(commentedText.contains("bare = true"), "A bare clone records core.bare")
        try commentedText.replacingOccurrences(of: "bare = true", with: "bare = true ; set by clone")
            .write(to: commentedConfig, atomically: true, encoding: .utf8)
        let commentedWorktree = root.appendingPathComponent("cleanup-commented-bare-topic")
        _ = try await GitService.run(["worktree", "add", "-q", "-b", "commented-topic", commentedWorktree.path, "main"], at: commentedBare.path)
        let bareHeadCheckedOut = await GitBranchProtection.isCheckedOut("main", inRepositoryAt: commentedWorktree.path)
        let bareTopicReport = await GitBranchProtection.report(at: commentedWorktree.path, in: commentedWorktree.path).branch
        try require(!bareHeadCheckedOut && bareTopicReport == .deletable("commented-topic"),
                    "The HEAD of a bare repository whose core.bare carries a comment isn't a checked out branch")
        _ = try await GitService.run(["rebase", "--abort"], at: rebasing.path)
        _ = try await GitService.run(["bisect", "reset"], at: bisecting.path)
        for worktree in [sharedRebasing, rebasing, bisecting] { _ = try await GitService.run(["worktree", "remove", "--force", worktree.path], at: local.path) }
        _ = try await GitService.run(["branch", "-D", "rebasing", "bisected"], at: local.path)
        let nested = local.appendingPathComponent("nested-lost")
        _ = try await GitService.run(["worktree", "add", "-q", "-b", "nested", nested.path], at: local.path)
        try FileManager.default.removeItem(at: nested.appendingPathComponent(".git"))
        let lostLink = await GitBranchProtection.report(at: WorkspacePath.canonical(nested), in: local.path).branch
        try require(lostLink == .deletable("nested"), "A nested worktree that lost its Git link is judged by its own registration, not the enclosing repository")
        let plain = local.appendingPathComponent("nested-plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let plainBranch = await GitBranchProtection.report(at: WorkspacePath.canonical(plain), in: local.path).branch
        try require(plainBranch == .unreadable, "A folder inside a repository never takes the enclosing repository's branch")
        try FileManager.default.removeItem(at: plain)
        try FileManager.default.removeItem(at: nested)
        _ = try await GitService.run(["worktree", "prune"], at: local.path)
        _ = try await GitService.run(["branch", "-D", "nested"], at: local.path)
        try require(DefaultBranch.names(remoteHeads: ["develop"]) == ["main", "master", "develop"], "main, master and remote HEADs are default branches")
        let reftable = local.appendingPathComponent(".git/reftable")
        try FileManager.default.createDirectory(at: reftable, withIntermediateDirectories: true)
        let reftableBranch = await GitBranchProtection.report(at: topic.path, in: local.path)
        let reftableCandidates = GitRepository.containing(topic.path).flatMap { GitBranchProtection.mergeCandidates(of: $0, headFiles: GitBranchProtection.remoteHeadFiles(in: $0.commonDirectory, remoteNames: [])) }
        try require(reftableBranch == .unreadable && reftableCandidates == nil,
                    "A repository whose references aren't stored in files is never judged, so its branch is never deleted")
        try FileManager.default.removeItem(at: reftable)
        try require(BranchCleanup.unchecked.failure != nil && BranchCleanup.unchecked.branch == nil && !BranchCleanup.unchecked.isDeleted,
                    "A branch that couldn't be checked is reported as kept")
        print("PASS branch deletion with a worktree: merged, unmerged, forced, default and detached")
        try await defaultBranchMergeTests(root: root)
    }

    static func defaultBranchMergeTests(root: URL) async throws {
        let heads = DefaultBranch.remoteHeads(in: "refs/remotes/origin/HEAD\trefs/remotes/origin/develop\nrefs/remotes/gh/team/HEAD\trefs/remotes/gh/team/trunk\nrefs/remotes/fork/HEAD\t")
        try require(heads == [DefaultBranch.RemoteHead(name: "develop", reference: "refs/remotes/origin/develop"),
                              DefaultBranch.RemoteHead(name: "trunk", reference: "refs/remotes/gh/team/trunk")],
                    "Remote HEADs name their default branch, even when the remote name has a slash")
        try require(DefaultBranch.RemoteHead(headFile: "refs/remotes/gh/team/HEAD", target: "refs/remotes/gh/team/trunk") == heads.last
                        && DefaultBranch.RemoteHead(headFile: "refs/remotes/fork/HEAD", target: "refs/remotes/origin/main") == nil
                        && DefaultBranch.RemoteHead(headFile: "refs/remotes/fork/main", target: "refs/remotes/fork/main") == nil,
                    "A remote HEAD file is read directly, and must point inside its own remote")
        let listed = GitService.worktreeEntries(in: "worktree /nonexistent/main\0HEAD 1234\0branch refs/heads/main\0\0worktree /nonexistent/bare\0bare\0\0"
                                                    + "worktree /nonexistent/detached\0HEAD 5678\0detached\0\0worktree /nonexistent/feature\0branch refs/heads/feature/x\0\0")
        try require(listed == [GitWorktreeEntry(path: "/nonexistent/main", branch: "main"), GitWorktreeEntry(path: "/nonexistent/bare"),
                               GitWorktreeEntry(path: "/nonexistent/detached"), GitWorktreeEntry(path: "/nonexistent/feature", branch: "feature/x")],
                    "The worktree list keeps each worktree with its branch, if any")
        let candidates = DefaultBranch.references(remoteHeads: [DefaultBranch.RemoteHead(name: "main", reference: "refs/remotes/origin/main")])
        try require(candidates == ["refs/remotes/origin/main", "refs/heads/main", "refs/heads/master", "refs/remotes/origin/master"],
                    "Default branch candidates are remote HEADs, then local and origin main or master")
        try require(DefaultBranch.references(remoteHeads: heads.reversed()).prefix(4)
                        == ["refs/remotes/origin/develop", "refs/remotes/gh/team/trunk", "refs/heads/develop", "refs/heads/trunk"],
                    "origin's HEAD comes first, then other remotes' HEADs and their local branches")
        let others = [DefaultBranch.RemoteHead(name: "b", reference: "refs/remotes/zeta/b"), DefaultBranch.RemoteHead(name: "a", reference: "refs/remotes/alpha/a")]
        try require(DefaultBranch.references(remoteHeads: others) == DefaultBranch.references(remoteHeads: others.reversed())
                        && DefaultBranch.references(remoteHeads: []) == ["refs/heads/main", "refs/heads/master", "refs/remotes/origin/main", "refs/remotes/origin/master"],
                    "Remote HEADs other than origin's are ordered by name, whatever order Git lists them in")
        let targets = DefaultBranch.mergeTargets(in: """
        refs/heads/main\trefs/remotes/origin/main\t
        refs/heads/main/old\t\t
        refs/heads/master\trefs/remotes/origin/master\t[gone]
        refs/remotes/origin/main
        """, candidates: candidates)
        try require(targets == ["refs/heads/main", "refs/remotes/origin/main", "refs/heads/master"],
                    "Merge targets are the default branches and their existing upstreams, without similarly named branches")

        let remote = root.appendingPathComponent("merge-remote.git")
        let local = root.appendingPathComponent("merge-local")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q", "--bare", "-b", "main", remote.path], at: root.path)
        _ = try await GitService.run(["init", "-q", "-b", "main"], at: local.path)
        try await commit("Initial", at: local.path)
        _ = try await GitService.run(["remote", "add", "origin", remote.path], at: local.path)
        _ = try await GitService.run(["push", "-q", "-u", "origin", "main"], at: local.path)
        let project = Project(url: local, terminals: [TerminalRecord(name: "Terminal")])

        let pushed = try await GitService.createWorktree(project: project, branch: "merge/pushed", root: root)
        try await commit("Pushed work", at: pushed.path)
        _ = try await GitService.run(["push", "-q", "-u", "origin", "merge/pushed"], at: pushed.path)
        try await GitService.removeWorktree(project: project, path: pushed.path)
        do {
            try await deleteBranch("merge/pushed", .merged(confirmed: nil), project: project)
            throw WorkspaceError(message: "FAIL: pushed but unmerged branch deleted")
        } catch let error as UnmergedBranchError {
            try require(error == UnmergedBranchError(branch: "merge/pushed", hasMainBranch: true),
                        "A branch merged only into its own upstream is refused")
        }
        let pushedLeft = try await GitService.run(["branch", "--list", "merge/pushed"], at: local.path)
        try require(!pushedLeft.isEmpty, "A pushed but unmerged branch is kept")

        _ = try await GitService.run(["checkout", "-q", "-b", "elsewhere"], at: local.path)
        try await commit("Other work", at: local.path)
        let landed = try await GitService.createWorktree(project: project, branch: "merge/landed", root: root)
        _ = try await GitService.run(["reset", "-q", "--hard", "main"], at: landed.path)
        try await commit("Landed work", at: landed.path)
        _ = try await GitService.run(["branch", "-f", "main", "merge/landed"], at: local.path)
        try await GitService.removeWorktree(project: project, path: landed.path)
        try await deleteBranch("merge/landed", .merged(confirmed: nil), project: project)
        let landedLeft = try await GitService.run(["branch", "--list", "merge/landed"], at: local.path)
        try require(landedLeft.isEmpty, "A branch merged into main is deleted while the main folder is on another branch")

        let upstreamOnly = try await GitService.createWorktree(project: project, branch: "merge/upstream", root: root)
        _ = try await GitService.run(["reset", "-q", "--hard", "main"], at: upstreamOnly.path)
        try await commit("Merged on the server", at: upstreamOnly.path)
        _ = try await GitService.run(["push", "-q", "origin", "merge/upstream:main"], at: upstreamOnly.path)
        try await GitService.removeWorktree(project: project, path: upstreamOnly.path)
        try await deleteBranch("merge/upstream", .merged(confirmed: nil), project: project)
        let upstreamLeft = try await GitService.run(["branch", "--list", "merge/upstream"], at: local.path)
        try require(upstreamLeft.isEmpty, "A branch merged into the remote main branch is deleted before the local main is updated")

        let tracking = try await GitService.createWorktree(project: project, branch: "merge/tracked", root: root)
        try await commit("Tracked by main", at: tracking.path)
        try await GitService.removeWorktree(project: project, path: tracking.path)
        _ = try await GitService.run(["branch", "--set-upstream-to=merge/tracked", "main"], at: local.path)
        do {
            try await deleteBranch("merge/tracked", .merged(confirmed: nil), project: project)
            throw WorkspaceError(message: "FAIL: branch deleted because main tracks it")
        } catch let error as UnmergedBranchError {
            try require(error.hasMainBranch, "A local branch that main tracks is not a merge target")
        }
        _ = try await GitService.run(["branch", "--set-upstream-to=origin/main", "main"], at: local.path)
        let trackedLeft = try await GitService.run(["branch", "--list", "merge/tracked"], at: local.path)
        try require(!trackedLeft.isEmpty, "An unmerged branch that main tracks is kept")
        try require(DefaultBranch.mergeTargets(in: "refs/heads/main\trefs/heads/dev\t[behind 2]\nrefs/heads/master\trefs/remotes/origin/master\t",
                                               candidates: ["refs/heads/main", "refs/heads/master"])
                        == ["refs/heads/main", "refs/heads/master", "refs/remotes/origin/master"],
                    "Only remote upstreams of the main branch are merge targets")

        try await deleteBranch("merge/pushed", .force, project: project)
        let forcedLeft = try await GitService.run(["branch", "--list", "merge/pushed"], at: local.path)
        try require(forcedLeft.isEmpty, "Forcing deletes a pushed but unmerged branch")

        let trunk = root.appendingPathComponent("merge-trunk")
        try FileManager.default.createDirectory(at: trunk, withIntermediateDirectories: true)
        _ = try await GitService.run(["init", "-q", "-b", "trunk"], at: trunk.path)
        try await commit("Initial", at: trunk.path)
        _ = try await GitService.run(["branch", "topic"], at: trunk.path)
        do {
            try await deleteBranch("topic", .merged(confirmed: nil), project: Project(url: trunk, terminals: [TerminalRecord(name: "Terminal")]))
            throw WorkspaceError(message: "FAIL: branch deleted without a known main branch")
        } catch let error as UnmergedBranchError {
            try require(!error.hasMainBranch && String(localized: error.reason).contains("main branch couldn’t be found"),
                        "Without a known main branch, a branch is never considered merged")
        }
        let topicLeft = try await GitService.run(["branch", "--list", "topic"], at: trunk.path)
        try require(!topicLeft.isEmpty, "A branch is kept when the main branch is unknown")
        print("PASS merged means merged into the repository's main branch")
    }

    private static func with(_ request: BridgeRequest, _ change: (inout BridgeRequest) -> Void) -> BridgeRequest {
        var request = request
        change(&request)
        return request
    }

    private static func deleteBranch(_ branch: String, _ removal: BranchRemoval, project: Project) async throws {
        let candidates = GitRepository.containing(project.path).flatMap { GitBranchProtection.mergeCandidates(of: $0, headFiles: GitBranchProtection.remoteHeadFiles(in: $0.commonDirectory, remoteNames: [])) } ?? []
        guard let deletion = try await GitService.deletion(of: branch, removal, mergeCandidates: candidates, at: project.path) else { return }
        try await GitService.deleteBranch(deletion, at: project.path)
    }

    private static func commit(_ message: String, at path: String) async throws {
        _ = try await GitService.run(["-c", "user.name=Heka Tests", "-c", "user.email=tests@example.invalid", "commit", "-q", "--allow-empty", "-m", message], at: path)
    }

    static func agentProcessTests(root: URL) async throws {
        let rolloutID = "01a17eea-ca62-7da2-ab9b-4fe86e40d6a3"
        try require(AgentProcess.codexSessionID(inRolloutPath: "/h/sessions/2026/10/27/rollout-2026-10-27T20-51-18-\(rolloutID).jsonl") == rolloutID
                    && AgentProcess.codexSessionID(inRolloutPath: "/h/sessions/notes.jsonl") == nil, "Read Codex session IDs from rollout paths")
        try require(AgentProcess.copilotSessionID(inPath: "/Users/me/.copilot/session-state/abc/events.jsonl") == "abc", "Read Copilot session IDs")
        try require(AgentProcess.copilotJournalPath(inPath: "/Volumes/Work/.copilot/session-state/abc/workspace.yaml") == "/Volumes/Work/.copilot/session-state/abc/events.jsonl",
                    "Follow the Copilot journal next to the file the agent opened")
        try require(AgentProcess.agent(named: ["2.1.312", "claude", "--resume"]) == .claude && AgentProcess.agent(named: ["zsh", "-l"]) == nil,
                    "Recognise agents by process or argument name")
        try require(AgentProcess.agent(processName: "2.1.312", arguments: ["claude", "--resume"]) == .claude
                    && AgentProcess.agent(processName: "node", arguments: ["node", "/opt/homebrew/bin/codex"]) == .codex
                    && AgentProcess.agent(processName: "Python", arguments: ["/usr/bin/python3", "/tools/claude"]) == .claude,
                    "Recognise agents by process name, argv[0] or the script run by an interpreter")
        try require(AgentProcess.agent(processName: "ssh", arguments: ["ssh", "codex"]) == nil
                    && AgentProcess.agent(processName: "vim", arguments: ["vim", "claude"]) == nil
                    && AgentProcess.agent(processName: "vim", arguments: ["vim", "/tmp/claude"]) == nil
                    && AgentProcess.agent(processName: "node", arguments: ["node", "claude"]) == nil
                    && AgentProcess.agent(processName: "zsh", arguments: ["/bin/zsh", "-l", "-i", "-c", "exec \"$@\"", "heka", "claude"]) == nil,
                    "A program merely given an agent name as argument is not an agent")

        let start = Date()
        let exact = AgentProcess(agent: .claude, startedAt: start.addingTimeInterval(-600), directory: "/repo", sessionID: "old")
        let recent = AgentProcess(agent: .codex, startedAt: start, directory: "/repo", sessionID: nil)
        let empty = AgentProcess(agent: .codex, startedAt: start.addingTimeInterval(60), directory: "/repo", sessionID: nil)
        let conversations = ["/repo": [
            AgentConversation(agent: .claude, sessionID: "new", title: "Autre conversation", updatedAt: start.addingTimeInterval(30)),
            AgentConversation(agent: .claude, sessionID: "old", title: "Corriger la connexion", updatedAt: start.addingTimeInterval(-300)),
            AgentConversation(agent: .codex, sessionID: "c1", title: String(repeating: "Long titre ", count: 8), updatedAt: start.addingTimeInterval(10)),
            AgentConversation(agent: .codex, sessionID: "c0", title: "Avant le lancement", updatedAt: start.addingTimeInterval(-60)),
        ]]
        let first = UUID(), second = UUID(), third = UUID()
        let titles = AgentProcess.titles(for: [first: exact, second: recent, third: empty], conversations: conversations)
        try require(titles[first] == "Corriger la connexion", "A known session ID picks its own conversation even when another is newer")
        try require(titles[second]?.count == 40 && titles[second]?.hasSuffix("…") == true, "Without a session ID, the conversation updated since launch is used and shortened")
        try require(titles[third] == nil, "Conversations older than the process or already claimed are never used")

        let fakeHome = root.appendingPathComponent("agent-home")
        let bin = root.appendingPathComponent("agent-bin")
        try FileManager.default.createDirectory(at: fakeHome.appendingPathComponent(".claude/sessions"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let fakeClaude = bin.appendingPathComponent("claude")
        try "#!/bin/sh\nsleep 10\n".write(to: fakeClaude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeClaude.path)
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "\"$0\"; true", fakeClaude.path]
        shell.currentDirectoryURL = root
        try shell.run()
        defer { shell.terminate() }
        var detected: AgentProcess?
        for _ in 0..<50 {
            detected = AgentProcess.find(under: shell.processIdentifier, fallbackDirectory: "/", claudeConfig: fakeHome.appendingPathComponent(".claude"))
            if detected != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let detected else { throw WorkspaceError(message: "FAIL: agent child process not found") }
        try require(detected.agent == .claude && detected.directory == WorkspacePath.canonical(root) && detected.sessionID == nil, "Find an agent child process and its directory")
        let childPID = agentChild(of: shell.processIdentifier)
        try #"{"pid":\#(childPID),"sessionId":"session-42"}"#.write(to: fakeHome.appendingPathComponent(".claude/sessions/\(childPID).json"), atomically: true, encoding: .utf8)
        let withSession = AgentProcess.find(under: shell.processIdentifier, fallbackDirectory: "/", claudeConfig: fakeHome.appendingPathComponent(".claude"))
        try require(withSession?.sessionID == "session-42" && withSession?.transcriptPath == nil, "Read the Claude session of the agent process")
        let sessionID = UUID().uuidString
        try #"{"pid":\#(childPID),"sessionId":"\#(sessionID)","cwd":"/Users/me/My Project"}"#.write(to: fakeHome.appendingPathComponent(".claude/sessions/\(childPID).json"), atomically: true, encoding: .utf8)
        let withTranscript = AgentProcess.find(under: shell.processIdentifier, fallbackDirectory: "/", claudeConfig: fakeHome.appendingPathComponent(".claude"))
        try require(withTranscript?.transcriptPath == fakeHome.appendingPathComponent(".claude/projects/-Users-me-My-Project/\(sessionID).jsonl").path,
                    "Locate the Claude transcript of the agent session")
        let customConfig = root.appendingPathComponent("custom-claude-config")
        try FileManager.default.createDirectory(at: customConfig.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        let thirdPartyBin = root.appendingPathComponent("third-party-bin")
        try FileManager.default.createDirectory(at: thirdPartyBin, withIntermediateDirectories: true)
        let thirdPartyClaude = thirdPartyBin.appendingPathComponent("claude")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: thirdPartyClaude)
        let signing = Process()
        signing.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signing.arguments = ["--force", "--sign", "-", thirdPartyClaude.path]
        try signing.run()
        signing.waitUntilExit()
        let customShell = Process()
        customShell.executableURL = URL(fileURLWithPath: "/bin/sh")
        customShell.arguments = ["-c", "\"$0\" 10; true", thirdPartyClaude.path]
        customShell.currentDirectoryURL = root
        customShell.environment = ["PATH": "/usr/bin:/bin", "CLAUDE_CONFIG_DIR": customConfig.path]
        try customShell.run()
        defer { customShell.terminate() }
        var customChild: Int32 = 0
        for _ in 0..<50 where customChild == 0 {
            customChild = agentChild(of: customShell.processIdentifier)
            if customChild == 0 { try await Task.sleep(for: .milliseconds(50)) }
        }
        try #"{"pid":\#(customChild),"sessionId":"custom-session"}"#.write(to: customConfig.appendingPathComponent("sessions/\(customChild).json"), atomically: true, encoding: .utf8)
        let custom = AgentProcess.find(under: customShell.processIdentifier, fallbackDirectory: "/", claudeConfig: fakeHome.appendingPathComponent(".claude"))
        try require(custom?.sessionID == "custom-session", "The CLAUDE_CONFIG_DIR of the running Claude process locates its session")
        try require(custom?.pid == customChild && custom?.isRunning == true && custom?.processGroup == getpgid(customChild),
                    "The detected agent keeps its process and group, to stop only it on a relaunch")
        let reused = custom.map { AgentProcess(agent: $0.agent, startedAt: $0.startedAt.addingTimeInterval(-60), directory: $0.directory,
                                               sessionID: $0.sessionID, pid: $0.pid) }
        try require(reused?.isRunning == false && reused?.processGroup == nil, "A reused process identifier isn't taken for the agent")
        let launched = Date()
        let attached = AgentProcess(agent: .claude, startedAt: launched, directory: "/p", sessionID: "s", transcriptPath: "/p/s.jsonl")
        let missedRead = AgentProcess(agent: .claude, startedAt: launched, directory: "/p", sessionID: nil).keepingTranscript(of: attached)
        try require(missedRead.transcriptPath == "/p/s.jsonl" && missedRead.sessionID == "s", "A missed session read keeps the attached journal")
        let cleared = AgentProcess(agent: .claude, startedAt: launched, directory: "/p", sessionID: "other").keepingTranscript(of: attached)
        try require(cleared.transcriptPath == nil, "A new session does not inherit the previous journal")
        print("PASS agent process detection and conversation titles")

        let terminalClaude = AgentProcess(agent: .claude, startedAt: launched, directory: "/p/sub", sessionID: "s1", skipsPermissions: true)
        let chosen = AgentOptions(model: .opus, effort: .high)
        try require(RuntimeRelaunch(process: terminalClaude, options: chosen, isNative: false, hasExited: false)
                    == .ready(AgentResume(agent: .claude, sessionID: "s1", skipsPermissions: true, isNative: true, model: "opus", effort: "high"), directory: "/p/sub"),
                    "A terminal Claude relaunches natively with its conversation, folder, permissions, model and effort")
        try require(RuntimeRelaunch(process: terminalClaude, options: AgentOptions(), isNative: false, hasExited: false)
                    == .ready(AgentResume(agent: .claude, sessionID: "s1", skipsPermissions: true, isNative: true), directory: "/p/sub"),
                    "Default model and effort let the runtime choose")
        let terminalCodex = AgentProcess(agent: .codex, startedAt: launched, directory: "/p", sessionID: "c1")
        try require(RuntimeRelaunch(process: terminalCodex, options: chosen, isNative: false, hasExited: false)
                    == .ready(AgentResume(agent: .codex, sessionID: "c1", isNative: true), directory: "/p"),
                    "Claude model names are never passed to another provider")
        let unknownSession = AgentProcess(agent: .codex, startedAt: launched, directory: "/p", sessionID: nil)
        try require(RuntimeRelaunch(process: unknownSession, options: AgentOptions(), isNative: false, hasExited: false) == .pending(.codex),
                    "A terminal agent whose conversation isn't found yet can't be relaunched")
        try require(RuntimeRelaunch(process: terminalClaude, options: chosen, isNative: true, hasExited: false) == .unavailable
                    && RuntimeRelaunch(process: nil, options: chosen, isNative: true, hasExited: false) == .unavailable
                    && RuntimeRelaunch(process: nil, options: chosen, isNative: false, hasExited: false) == .unavailable
                    && RuntimeRelaunch(process: terminalClaude, options: chosen, isNative: false, hasExited: true) == .unavailable
                    && RuntimeRelaunch(process: terminalClaude, options: chosen, isNative: false, hasExited: false, returnsToShell: false) == .unavailable,
                    "Native sessions, plain shells, ended terminals and terminals that close with their agent offer no relaunch")
        let relaunching = RuntimeRelaunch(process: nil, options: chosen, isNative: true, hasExited: false, relaunching: .claude)
        try require(relaunching == .relaunching(.claude) && relaunching.agent == .claude && relaunching.isRelaunching && !relaunching.isReady,
                    "A relaunch in progress keeps its agent while the terminal process is replaced")
        print("PASS relaunch a terminal agent with the native runtime")

        let rawAgent = ForegroundAgent.Probe(agentGroup: 200, foregroundGroup: 200, generatesSignals: false)
        let target = ForegroundAgent(pid: 201, shellPID: 100, probe: rawAgent)
        try require(target == ForegroundAgent(pid: 201, shellPID: 100, probe: rawAgent) && target?.group == 200 && target?.pid == 201,
                    "An agent whose process group owns the terminal can be stopped for a relaunch")
        try require(ForegroundAgent(pid: 201, shellPID: 100, probe: .init(agentGroup: 200, foregroundGroup: 100, generatesSignals: false)) == nil,
                    "A suspended agent, with the shell in the foreground, isn't relaunched")
        try require(ForegroundAgent(pid: 201, shellPID: 100, probe: .init(agentGroup: 200, foregroundGroup: 300, generatesSignals: false)) == nil,
                    "An agent behind another foreground program isn't relaunched")
        try require(ForegroundAgent(pid: 201, shellPID: 100, probe: .init(agentGroup: 100, foregroundGroup: 100, generatesSignals: false)) == nil
                    && ForegroundAgent(pid: 201, shellPID: 100, probe: .init(agentGroup: nil, foregroundGroup: 200, generatesSignals: false)) == nil
                    && ForegroundAgent(pid: 0, shellPID: 100, probe: rawAgent) == nil,
                    "An agent sharing the shell's group, or already gone, is never signalled")
        if let target {
            try require(target.acceptsInterrupt(rawAgent) && target.isRunning(rawAgent), "Ctrl-C goes to an agent reading raw keys")
            let cooked = ForegroundAgent.Probe(agentGroup: 200, foregroundGroup: 200, generatesSignals: true)
            try require(!target.acceptsInterrupt(cooked) && target.isRunning(cooked),
                        "No Ctrl-C once the agent has left raw mode: it would be a SIGINT that also ends a restored terminal")
            let exited = ForegroundAgent.Probe(agentGroup: nil, foregroundGroup: 300, generatesSignals: false)
            try require(!target.acceptsInterrupt(exited) && !target.isRunning(exited),
                        "Once the agent exits, a nested shell in the foreground gets neither Ctrl-C nor a signal")
            let backgrounded = ForegroundAgent.Probe(agentGroup: 200, foregroundGroup: 100, generatesSignals: false)
            try require(!target.acceptsInterrupt(backgrounded) && target.isRunning(backgrounded),
                        "Ctrl-C goes only to the agent's group while it owns the terminal")
            try require(!target.isRunning(.init(agentGroup: 999, foregroundGroup: 999, generatesSignals: false)),
                        "A reused process identifier in another group isn't the agent")
        }
        print("PASS stop only the relaunched agent's process group")

        let now = Date()
        try require(AgentStatus(claudeStatus: "busy") == .working && AgentStatus(claudeStatus: "shell") == .working
                    && AgentStatus(claudeStatus: "idle") == .ready && AgentStatus(claudeStatus: "waiting") == .waitingForInput
                    && AgentStatus(claudeStatus: "unknown") == nil, "Map Claude session statuses")
        try require(AgentStatus(screen: ["  Would you like to run the following command?", "› 1. Yes, proceed"], lastOutput: now, now: now) == .waitingForInput,
                    "An approval prompt on screen means the agent waits for input")
        try require(AgentStatus(screen: ["• Working (3s • esc to interrupt)"], lastOutput: now.addingTimeInterval(-0.5), now: now) == .working,
                    "Recent output means the agent is working")
        try require(AgentStatus(screen: ["› Ask Codex to do anything"], lastOutput: now.addingTimeInterval(-10), now: now) == .ready,
                    "A quiet agent without prompt is ready")
        print("PASS agent status")

        let menu = TerminalPrompt(screen: ["1. Earlier list item", "", "╭──────────╮", "│ Which database? │", "│ ❯ 1. SQLite │", "│   2. Postgres │",
                                           "│   3. Type something. │", "╰──────────╯", "Enter to select · Esc to cancel"], isWaiting: false)
        try require(menu?.options.map(\.label) == ["SQLite", "Postgres", "Type something."] && menu?.options.first?.isSelected == true
                        && menu?.lines.first == "1. Earlier list item" && menu?.lines.contains("Which database?") == true && menu?.lines.contains("") == false,
                    "A selection menu on screen becomes a prompt with its options, without the frame")
        try require(TerminalPrompt(screen: ["Here are the steps:", "1. Build", "2. Test", "❯ "], isWaiting: false) == nil,
                    "A numbered list without a selected option is not a menu")
        let waiting = TerminalPrompt(screen: ["Do you want to proceed? (y/n)"], isWaiting: true)
        try require(waiting?.options == [] && waiting?.lines == ["Do you want to proceed? (y/n)"],
                    "A waiting agent without a menu still shows its prompt")
        try require(TerminalPrompt(screen: (1...40).map { "line \($0)" }, isWaiting: true)?.lines.count == TerminalPrompt.maximumLines,
                    "A prompt keeps only the last lines of the screen")
        print("PASS terminal prompt")

        let fm = FileManager.default
        let sessionJournal = root.appendingPathComponent("claude/session.jsonl")
        let subagents = sessionJournal.deletingPathExtension().appendingPathComponent("subagents")
        try fm.createDirectory(at: subagents, withIntermediateDirectories: true)
        try Data().write(to: sessionJournal)
        let runStart = Date().addingTimeInterval(-60)
        func spawn(_ id: String, metadata: String?, modified: Date, journal content: String = "{}\n") throws {
            let journal = subagents.appendingPathComponent("agent-\(id).jsonl")
            try Data(content.utf8).write(to: journal)
            try fm.setAttributes([.modificationDate: modified], ofItemAtPath: journal.path)
            if let metadata { try Data(metadata.utf8).write(to: subagents.appendingPathComponent("agent-\(id).meta.json")) }
        }
        try spawn("old", metadata: #"{"description":"Previous run"}"#, modified: runStart.addingTimeInterval(-10))
        try spawn("running", metadata: #"{"description":"Explore the sidebar","agentType":"Explore"}"#, modified: Date())
        try spawn("done", metadata: #"{"description":"  ","name":"code-review","finished":true}"#, modified: Date())
        try spawn("stale", metadata: #"{"description":"Long finished","finished":true}"#, modified: runStart.addingTimeInterval(1))
        try spawn("stopped", metadata: #"{"description":"Cancelled","stoppedByUser":true,"finished":true}"#, modified: Date())
        try spawn("bare", metadata: nil, modified: Date())
        try spawn("answered", metadata: #"{"description":"Legacy background agent"}"#, modified: Date(),
                  journal: #"{"type":"assistant","message":{"stop_reason":"tool_use"}}"# + "\n" + #"{"type":"user","message":{}}"# + "\n"
                    + #"{"type":"assistant","message":{"stop_reason":"end_turn"}}"# + "\n" + #"{"type":"attachment"}"# + "\n")
        try Data("{}".utf8).write(to: subagents.appendingPathComponent("agent-running.forked-skill.json"))
        let process = AgentProcess(agent: .claude, startedAt: runStart, directory: root.path, sessionID: "session", transcriptPath: sessionJournal.path)
        let catalog = ClaudeSubagents()
        let listed = Dictionary(uniqueKeysWithValues: await catalog.list(of: process, now: runStart.addingTimeInterval(ClaudeSubagents.finishedVisibility + 30))
            .map { ($0.journal.lastPathComponent, $0) })
        try require(Set(listed.keys) == ["agent-running.jsonl", "agent-done.jsonl", "agent-stale.jsonl", "agent-stopped.jsonl", "agent-bare.jsonl", "agent-answered.jsonl"],
                    "List the subagents of the current run only")
        try require(listed["agent-running.jsonl"]?.title == "Explore the sidebar" && listed["agent-running.jsonl"]?.status == .working
                    && listed["agent-done.jsonl"]?.title == "code-review" && listed["agent-done.jsonl"]?.status == .done
                    && listed["agent-stopped.jsonl"]?.status == .stopped && listed["agent-bare.jsonl"]?.status == .working
                    && listed["agent-answered.jsonl"]?.status == .done,
                    "Read subagent titles and statuses from their metadata")
        try require(listed["agent-done.jsonl"]?.isVisible == true && listed["agent-stale.jsonl"]?.isVisible == false
                    && listed["agent-running.jsonl"]?.isVisible == true, "Finished subagents leave the sidebar after a while, running ones stay")
        let abandoned = await catalog.list(of: process, now: Date().addingTimeInterval(ClaudeSubagents.abandonment + 60))
        try require(abandoned.first { $0.journal.lastPathComponent == "agent-bare.jsonl" }?.status == .stopped
                    && abandoned.allSatisfy { !$0.isVisible }, "A silent unfinished subagent is eventually treated as stopped")
        let fresh = await ClaudeSubagents().list(of: process).map(\.id)
        let cached = await catalog.list(of: process).map(\.id)
        try require(cached == fresh
                    && Set(listed.values.map(\.id)).count == listed.count, "Subagent identifiers are stable and distinct")
        let runningMetadata = subagents.appendingPathComponent("agent-running.meta.json")
        try Data(#"{"description":"Explore the sidebar","finished":true}"#.utf8).write(to: runningMetadata)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: runningMetadata.path)
        let updated = await catalog.list(of: process)
        try require(updated.first { $0.journal.lastPathComponent == "agent-running.jsonl" }?.status == .done,
                    "Cached subagents pick up metadata changes")
        let codex = AgentProcess(agent: .codex, startedAt: runStart, directory: root.path, sessionID: "session", transcriptPath: sessionJournal.path)
        let codexSubagents = await catalog.list(of: codex)
        try require(codexSubagents.isEmpty, "Only Claude sessions have subagent journals")
        let longDirectory = root.appendingPathComponent("claude/long/subagents")
        try fm.createDirectory(at: longDirectory, withIntermediateDirectories: true)
        let report = String(repeating: "x", count: 200_000)
        let longJournal = #"{"type":"assistant","message":{"stop_reason":"tool_use"}}"# + "\n"
            + #"{"type":"assistant","message":{"stop_reason":"end_turn","content":""# + report + #""}}"# + "\n"
        try Data(longJournal.utf8).write(to: longDirectory.appendingPathComponent("agent-long.jsonl"))
        let long = await catalog.list(in: longDirectory, since: runStart)
        try require(long.first?.status == .done, "A final answer longer than the read window still ends the subagent")
        print("PASS Claude subagents")
    }

    static func terminalLayoutTests() throws {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let pair = TerminalLayout.split(.horizontal, [.terminal(a), .terminal(b)])
        try require(DropEdge(location: CGPoint(x: 10, y: 50), in: CGSize(width: 200, height: 100)) == .leading
                    && DropEdge(location: CGPoint(x: 190, y: 50), in: CGSize(width: 200, height: 100)) == .trailing
                    && DropEdge(location: CGPoint(x: 100, y: 5), in: CGSize(width: 200, height: 100)) == .top
                    && DropEdge(location: CGPoint(x: 100, y: 95), in: CGSize(width: 200, height: 100)) == .bottom
                    && DropEdge(location: CGPoint(x: 100, y: 400), in: CGSize(width: 200, height: 100)) == .bottom
                    && DropEdge(location: .zero, in: .zero) == .trailing, "Map a drop location to the nearest pane edge")
        try require(DropEdge.leading.axis == .horizontal && DropEdge.bottom.axis == .vertical
                    && DropEdge.leading.insertsBefore && DropEdge.top.insertsBefore && !DropEdge.trailing.insertsBefore,
                    "Drop edges carry their split axis and side")
        try require(TerminalLayout.terminal(a).inserting(b, beside: a, edge: .leading) ≈ .split(.horizontal, [.terminal(b), .terminal(a)])
                    && TerminalLayout.terminal(a).inserting(b, beside: a, edge: .bottom) ≈ .split(.vertical, [.terminal(a), .terminal(b)]),
                    "Insert before or after a single pane")
        try require(pair.inserting(c, beside: a, edge: .trailing) ≈ .split(.horizontal, [.terminal(a), .terminal(c), .terminal(b)])
                    && pair.inserting(c, beside: b, edge: .leading) ≈ .split(.horizontal, [.terminal(a), .terminal(c), .terminal(b)])
                    && pair.inserting(c, beside: a, edge: .leading) ≈ .split(.horizontal, [.terminal(c), .terminal(a), .terminal(b)]),
                    "Insert along the same axis without nesting")
        try require(pair.inserting(c, beside: b, edge: .top) ≈ .split(.horizontal, [.terminal(a), .split(.vertical, [.terminal(c), .terminal(b)])]),
                    "Insert across the axis nests a split around the target")
        try require(pair.inserting(c, beside: d, edge: .top) ≈ pair && pair.inserting(a, beside: b, edge: .top) ≈ pair
                    && pair.inserting(a, beside: a, edge: .top) ≈ pair, "Insert ignores unknown targets, present terminals and itself")
        try require(pair.moving(a, beside: a, edge: .trailing) ≈ pair && TerminalLayout.terminal(a).moving(a, beside: a, edge: .top) ≈ .terminal(a),
                    "Dropping a pane on itself changes nothing")
        try require(pair.moving(a, beside: b, edge: .trailing) ≈ .split(.horizontal, [.terminal(b), .terminal(a)])
                    && pair.moving(b, beside: a, edge: .trailing) ≈ pair,
                    "Move a pane within the same split")
        try require(pair.moving(a, beside: b, edge: .bottom) ≈ .split(.vertical, [.terminal(b), .terminal(a)]),
                    "Moving across the axis collapses the emptied split")
        let nested = TerminalLayout.split(.horizontal, [.terminal(a), .split(.vertical, [.terminal(b), .split(.horizontal, [.terminal(c), .terminal(d)])])])
        try require(nested.removing(b) ≈ .split(.horizontal, [.terminal(a), .terminal(c), .terminal(d)]),
                    "Removing a pane flattens same-axis nesting")
        try require(nested.moving(b, beside: a, edge: .leading) ≈ .split(.horizontal, [.terminal(b), .terminal(a), .terminal(c), .terminal(d)]),
                    "Moving keeps the layout normalised")
        try require(nested.moving(d, beside: b, edge: .bottom) ≈ .split(.horizontal, [.terminal(a), .split(.vertical, [.terminal(b), .terminal(d), .terminal(c)])]),
                    "Moving out of a nested split collapses it into its parent")
        try require(pair.moving(b, beside: a, edge: .trailing) == pair && pair.moving(a, beside: b, edge: .leading) == pair
                    && nested.moving(d, beside: c, edge: .trailing) == nested && nested.moving(c, beside: d, edge: .leading) == nested,
                    "A move that leaves the panes in place keeps the layout and its split identifiers")
        let moved = nested.moving(b, beside: a, edge: .leading)
        try require(moved.id == nested.id, "A real move keeps the identity of the surviving split")
        try require(pair.moving(c, beside: a, edge: .top) ≈ .split(.horizontal, [.split(.vertical, [.terminal(c), .terminal(a)]), .terminal(b)]),
                    "Moving a terminal from elsewhere inserts it")
        let legacy = #"{"split":{"_0":"horizontal","_1":[{"terminal":{"_0":"\#(a.uuidString)"}},{"terminal":{"_0":"\#(b.uuidString)"}}]}}"#
        let decoded = try JSONDecoder().decode(TerminalLayout.self, from: Data(legacy.utf8))
        try require(decoded ≈ pair, "Layouts saved before split identifiers still load")
        let reloaded = try JSONDecoder().decode(TerminalLayout.self, from: JSONEncoder().encode(decoded))
        try require(reloaded == decoded, "A split keeps its identifier on disk")
        let empty = try JSONDecoder().decode(TerminalLayout.self, from: Data(#"{"split":{"_0":"vertical","_1":[]}}"#.utf8))
        try require(empty.terminalIDs.isEmpty && !empty.isSplit && empty.firstTerminalID == empty.id, "An empty split read from disk is harmless")
        try require(pair.removing(a)?.id == b && TerminalLayout.split(.horizontal, [.terminal(a), .terminal(b), .terminal(c)], id: d).removing(a)?.id == d,
                    "Closing the first pane keeps the identity of its split")
        print("PASS terminal layout drops")
    }

    static func toonTests() throws {
        func encoded(_ json: String) throws -> String { try ToonEncoder.encode(Data(json.utf8)) }
        let cases: [(name: String, json: String, toon: String)] = [
            ("Unquoted and quoted strings", ##"{"a":"hello world","b":"","c":" pad","d":"true","e":"42","f":"05","g":"-x","h":"a:b","i":"say \"hi\"","j":"a,b","k":"[x]","l":"{y}","m":"back\\slash","n":"x#","o":"#x"}"##,
             ##"a: hello world\##nb: ""\##nc: " pad"\##nd: "true"\##ne: "42"\##nf: "05"\##ng: "-x"\##nh: "a:b"\##ni: "say \"hi\""\##nj: "a,b"\##nk: "[x]"\##nl: "{y}"\##nm: "back\\slash"\##nn: x#\##no: "#x""##),
            ("Escapes and control characters", ##"{"a":"line\nbreak","b":"tab\there","c":"cr\rx","d":"\u0001"}"##,
             ##"a: "line\nbreak"\##nb: "tab\there"\##nc: "cr\rx"\##nd: "\u0001""##),
            ("Unicode stays literal", ##"{"a":"café","b":"日本語","c":"😀 ok"}"##,
             ##"a: café\##nb: 日本語\##nc: 😀 ok"##),
            ("Canonical numbers", ##"{"a":[1,1.5,-0.5,100.0,1000000.0,1e-06,1e+21,1.5e-07,-0.0,0.1,123456789012345]}"##,
             ##"a[11]: 1,1.5,-0.5,100,1000000,0.000001,1e+21,1.5e-7,0,0.1,123456789012345"##),
            ("Booleans and null", ##"{"a":true,"b":false,"c":null}"##,
             ##"a: true\##nb: false\##nc: null"##),
            ("Nested objects", ##"{"a":{"b":{"c":1}},"d":2}"##,
             ##"a:\##n  b:\##n    c: 1\##nd: 2"##),
            ("Empty array and object", ##"{"a":[],"b":{},"c":1}"##,
             ##"a: []\##nb:\##nc: 1"##),
            ("Primitive array", ##"{"tags":["a","b c","d,e",1,true,null]}"##,
             ##"tags[6]: a,b c,"d,e",1,true,null"##),
            ("Tabular array", ##"{"users":[{"id":1,"name":"Ada","role":"admin"},{"id":2,"name":"Bob","role":"user"}]}"##,
             ##"users[2]{id,name,role}:\##n  1,Ada,admin\##n  2,Bob,user"##),
            ("Tabular array quotes cells", ##"{"rows":[{"id":1,"name":"a,b"},{"id":2,"name":"x: y"}]}"##,
             ##"rows[2]{id,name}:\##n  1,"a,b"\##n  2,"x: y""##),
            ("Tabular with quoted header", ##"{"rows":[{"a-b":1,"c":2},{"a-b":3,"c":4}]}"##,
             ##"rows[2]{"a-b",c}:\##n  1,2\##n  3,4"##),
            ("Array of arrays", ##"{"pairs":[[1,2],[3,4]]}"##,
             ##"pairs[2]:\##n  - [2]: 1,2\##n  - [2]: 3,4"##),
            ("Array of arrays with empty", ##"{"pairs":[[],[1]]}"##,
             ##"pairs[2]:\##n  - [0]:\##n  - [1]: 1"##),
            ("Mixed array", ##"{"items":[1,{"a":1},"x",[2,3]]}"##,
             ##"items[4]:\##n  - 1\##n  - a: 1\##n  - x\##n  - [2]: 2,3"##),
            ("List item objects", ##"{"items":[{"id":1,"tags":["a"]},{"id":2,"extra":true}]}"##,
             ##"items[2]:\##n  - id: 1\##n    tags[1]: a\##n  - id: 2\##n    extra: true"##),
            ("List item with nested first field", ##"{"items":[{"a":{"b":1},"c":2},{"a":{"b":3},"c":4,"d":5}]}"##,
             ##"items[2]:\##n  - a:\##n      b: 1\##n    c: 2\##n  - a:\##n      b: 3\##n    c: 4\##n    d: 5"##),
            ("List item with array of objects first", ##"{"items":[{"n":1,"rows":[{"x":1},{"x":2}]},{"n":2,"rows":[]}]}"##,
             ##"items[2]:\##n  - n: 1\##n    rows[2]{x}:\##n      1\##n      2\##n  - n: 2\##n    rows: []"##),
            ("List item with empty object", ##"{"items":[{},{"a":1}]}"##,
             ##"items[2]:\##n  -\##n  - a: 1"##),
            ("Nested uniform column", ##"{"rows":[{"id":1,"pos":{"x":1,"y":2}},{"id":2,"pos":{"x":3,"y":4}}]}"##,
             ##"rows[2]{id,pos{x,y}}:\##n  1,1,2\##n  2,3,4"##),
            ("Keyed tabular object", ##"{"scores":{"ada":{"a":1,"b":2},"bob":{"a":3,"b":4}}}"##,
             ##"scores[2:]{a,b}:\##n  ada: 1,2\##n  bob: 3,4"##),
            ("Single entry object nests", ##"{"scores":{"ada":{"a":1,"b":2}}}"##,
             ##"scores:\##n  ada:\##n    a: 1\##n    b: 2"##),
            ("Root array of primitives", ##"[1,2,3]"##,
             ##"[3]: 1,2,3"##),
            ("Root empty array", ##"[]"##,
             ##"[]"##),
            ("Root tabular array", ##"[{"id":1,"v":"a"},{"id":2,"v":"b"}]"##,
             ##"[2]{id,v}:\##n  1,a\##n  2,b"##),
            ("Root keyed tabular object", ##"{"ada":{"a":1},"bob":{"a":2}}"##,
             ##"[2:]{a}:\##n  ada: 1\##n  bob: 2"##),
            ("Key order puts ok, message, id, name first", ##"{"ok":false,"message":"m","id":"i","name":"n","alpha":2,"zeta":1}"##,
             ##"ok: false\##nmessage: m\##nid: i\##nname: n\##nalpha: 2\##nzeta: 1"##),
            ("Dotted and numeric keys", ##"{"":4,"1a":2,"_u":3,"a.b":1,"sp ace":5}"##,
             ##""": 4\##n"1a": 2\##n_u: 3\##na.b: 1\##n"sp ace": 5"##),
            ("Whitespace edge strings", ##"{"a":"  ","b":"x ","c":"\tx"}"##,
             ##"a: "  "\##nb: "x "\##nc: "\tx""##),
            ("Root primitive string", ##""hello""##,
             ##"hello"##),
            ("Root primitive needing quotes", ##""-1""##,
             ##""-1""##),
            ("Root null", ##"null"##,
             ##"null"##)
        ]
        for (name, json, toon) in cases {
            let output = try encoded(json)
            try require(output == toon, "TOON encoding: " + name)
        }
        let numbers = try encoded(#"{"n":[1.0,2.50,-0,1e3,0.30000000000000004]}"#)
        try require(numbers == "n[5]: 1,2.5,0,1000,0.30000000000000004", "Numbers are written in their canonical form")
        let list = try encoded(#"{"a":[1]}"#)
        try require(list == "a[1]: 1" && !list.hasSuffix("\n"), "No trailing newline")
        try require((try? ToonEncoder.encode(Data("{broken".utf8))) == nil, "Invalid JSON is refused")
        print("PASS TOON encoder")

        let workspace = ##"{"ok":true,"workspace":{"version":1,"selection":"2D1A0E5B-0001-4000-8000-000000000001","folders":[{"id":"2D1A0E5B-0002-4000-8000-000000000002","name":"Apps","sourcePath":"/Users/me/Apps"}],"projects":[{"id":"2D1A0E5B-0003-4000-8000-000000000003","name":"Heka","path":"/Users/me/Heka","folderID":"2D1A0E5B-0002-4000-8000-000000000002","worktreeGroups":[],"worktrees":[{"id":"2D1A0E5B-0004-4000-8000-000000000004","name":"Principal","path":"/Users/me/Heka","isPrimary":true,"layouts":[],"terminals":[{"id":"2D1A0E5B-0005-4000-8000-000000000005","name":"Review","hasCustomName":false,"resume":{"agent":"claude","sessionID":"s-1","skipsPermissions":false}},{"id":"2D1A0E5B-0006-4000-8000-000000000006","name":"Server","hasCustomName":true}]},{"id":"2D1A0E5B-0007-4000-8000-000000000007","name":"feat/cli","path":"/Users/me/.heka/Heka-feat-cli","isPrimary":false,"layouts":[],"terminals":[]}]}]}}"##
        let workspaceTOON = ##"""
ok: true
workspace:
  folders[1]{id,name,sourcePath}:
    2D1A0E5B-0002-4000-8000-000000000002,Apps,/Users/me/Apps
  projects[1]:
    - id: 2D1A0E5B-0003-4000-8000-000000000003
      name: Heka
      folderID: 2D1A0E5B-0002-4000-8000-000000000002
      path: /Users/me/Heka
      worktreeGroups: []
      worktrees[2]:
        - id: 2D1A0E5B-0004-4000-8000-000000000004
          name: Principal
          isPrimary: true
          layouts: []
          path: /Users/me/Heka
          terminals[2]:
            - id: 2D1A0E5B-0005-4000-8000-000000000005
              name: Review
              hasCustomName: false
              resume:
                agent: claude
                sessionID: s-1
                skipsPermissions: false
            - id: 2D1A0E5B-0006-4000-8000-000000000006
              name: Server
              hasCustomName: true
        - id: 2D1A0E5B-0007-4000-8000-000000000007
          name: feat/cli
          isPrimary: false
          layouts: []
          path: /Users/me/.heka/Heka-feat-cli
          terminals: []
  selection: 2D1A0E5B-0001-4000-8000-000000000001
  version: 1
"""##
        let workspaceOutput = try encoded(workspace)
        try require(workspaceOutput == workspaceTOON, "heka list is encoded as TOON")
        print("PASS TOON heka list")

        let environment = ["HEKA_FORMAT": "toon"]
        let flagged = try AgentOutputFormat.extract(from: ["--format", "toon", "list"], environment: [:])
        try require(flagged.format == .toon && flagged.arguments == ["list"], "--format toon is read before the command")
        let trailing = try AgentOutputFormat.extract(from: ["terminal", "read", "--terminal", "T", "--format", "json"], environment: environment)
        try require(trailing.format == .json && trailing.arguments == ["terminal", "read", "--terminal", "T"], "--format can follow the command and beats HEKA_FORMAT")
        let separated = try AgentOutputFormat.extract(from: ["terminal", "send", "--terminal", "T", "--", "--format", "toon"], environment: [:])
        try require(separated.format == .json && separated.arguments == ["terminal", "send", "--terminal", "T", "--", "--format", "toon"], "--format after -- is text, not an option")
        let child = try AgentOutputFormat.extract(from: ["--format", "toon", "terminal", "create", "--", "claude", "--format", "json"], environment: [:])
        try require(child.format == .toon && child.arguments == ["terminal", "create", "--", "claude", "--format", "json"], "A child command keeps its own --format")
        let fromEnvironment = try AgentOutputFormat.extract(from: ["list"], environment: environment)
        try require(fromEnvironment.format == .toon && fromEnvironment.arguments == ["list"], "HEKA_FORMAT applies without the flag")
        let plain = try AgentOutputFormat.extract(from: ["list"], environment: ["HEKA_FORMAT": ""])
        try require(plain.format == .json, "JSON stays the default")
        for (arguments, variables) in [(["list", "--format", "yaml"], [:]), (["list"], ["HEKA_FORMAT": "xml"]), (["list", "--format"], [:]), (["--format", "--", "x"], [:])] as [([String], [String: String])] {
            try require((try? AgentOutputFormat.extract(from: arguments, environment: variables)) == nil, "Refuse \(arguments) with \(variables)")
        }
        let reply = Data(#"{"ok":false,"message":"No project"}"#.utf8)
        try require(AgentOutputFormat.json.render(reply) == #"{"ok":false,"message":"No project"}"# && AgentOutputFormat.toon.render(reply) == "ok: false\nmessage: No project", "Replies are rendered in the chosen format")
        try require(AgentOutputFormat.toon.render(Data("not json".utf8)) == "not json", "A reply that is not JSON is printed as received")
        print("PASS CLI output format")
    }

    static func homeAbbreviationTests() throws {
        let home = NSHomeDirectory()
        try require(home.abbreviatingHome == "~" && (home + "/").abbreviatingHome == "~" && (home + "/Projects/App").abbreviatingHome == "~/Projects/App",
                    "Abbreviate the home folder and paths inside it")
        try require((home + "y").abbreviatingHome == home + "y" && (home + "y/App").abbreviatingHome == home + "y/App",
                    "Keep a sibling folder that only shares the home prefix")
        try require(("/Volumes/Backup" + home).abbreviatingHome == "/Volumes/Backup" + home && "/tmp/App".abbreviatingHome == "/tmp/App",
                    "Keep the home path when it appears after the start")
        print("PASS home folder abbreviation")
    }

    static func agentChild(of pid: Int32) -> Int32 {
        var buffer = [Int32](repeating: 0, count: 16)
        let bytes = proc_listpids(UInt32(PROC_PPID_ONLY), UInt32(pid), &buffer, Int32(buffer.count * 4))
        return bytes > 0 ? buffer[0] : 0
    }
}

private extension Optional {
    func unwrapped() throws -> Wrapped {
        guard let self else { throw WorkspaceError(message: "FAIL: unexpected nil") }
        return self
    }
}

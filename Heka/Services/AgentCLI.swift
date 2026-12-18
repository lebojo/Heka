import Foundation

enum AgentCLI {
    static let help = String(localized: """
    heka — organize the terminals and worktrees of the running app

    heka list
    heka project add /path/to/project
    heka terminal create [--name NAME] [--project UUID] [--worktree UUID] [-- COMMAND ARGUMENTS…]
    heka worktree create --branch BRANCH [--name NAME] [--project UUID] [--group UUID|NAME] [-- COMMAND ARGUMENTS…]
    heka worktree delete --worktree UUID [--delete-branch [--force-branch]] [--force]
    heka terminal send --terminal UUID [--enter] (-- TEXT… | --stdin)
    heka terminal send --terminal UUID --key KEY [--key KEY…]
    heka terminal read --terminal UUID [--lines N | --reply | --messages N]
    heka terminal wait --terminal UUID [--idle SECONDS | --exit] [--timeout SECONDS]
    heka terminal close --terminal UUID [--force]
    heka agent create --agent claude|codex|copilot|opencode [--name NAME] [--model MODEL] [--effort EFFORT] [--mode MODE] [--project UUID] [--worktree UUID] [-- PROMPT… | --stdin]
    heka agent send|read|wait|close …
    heka group create --name NAME [--project UUID] [--worktree UUID…]
    heka group add --group UUID|NAME --worktree UUID [--worktree UUID…]
    heka group remove --group UUID|NAME --worktree UUID [--worktree UUID…]
    heka group delete --group UUID|NAME
    Any command accepts --format toon|json before --.

    From a Heka terminal, the project and worktree are implicit.
    Elsewhere, they are inferred from the current folder if it belongs to a project open in Heka.
    Child commands are passed as arguments, without shell interpretation.
    Examples:
      heka terminal create --name Review -- claude "Review the changes"
      heka worktree create --branch feature/tests -- codex "Add the tests"
    Each creation returns the identifiers and path as JSON.
    --format toon (or HEKA_FORMAT=toon) prints replies in TOON, a compact notation that costs fewer tokens than JSON on lists such as heka list; the flag wins over the variable. JSON stays the default, for scripts and jq.
    An existing branch is opened as is; otherwise it is created from the project’s HEAD.
    worktree delete closes its terminals and erases its folder; by default, the branch and its commits stay in the repository.
    With --delete-branch, the branch is deleted too if it’s merged into the repository’s main branch; otherwise nothing is removed. Add --force-branch to delete it even if it isn’t, losing its unmerged commits.
    The repository’s main branch and a branch checked out elsewhere are never deleted.
    Without --force, a worktree with uncommitted changes or untracked files, or with an agent working in another terminal, is kept; --force never deletes an unmerged branch.
    A project’s main folder can’t be deleted. From its own worktree, the command replies once everything is checked, then closes the current terminal and deletes the worktree.
    terminal send types TEXT into another terminal, or the standard input with --stdin. With --enter, the text is submitted as one message, like pressing Return; --enter alone just presses Return.
    --key presses keys one after the other, in order: enter, escape, tab, shift-tab, backspace, delete, space, up, down, left, right, home, end, page-up, page-down, ctrl-a … ctrl-z.
    terminal read prints the last lines of a terminal (50 by default, 10,000 at most) as output.
    For Claude, Codex, Copilot and OpenCode, --reply prints instead the agent’s answer to the last message as output, and --messages N the last N messages of its conversation (200 at most) as messages.
    terminal wait returns once the terminal has printed nothing for --idle SECONDS (5 by default), or once its command has exited with --exit. It gives up after --timeout SECONDS (120 by default, 3,600 at most) with ok: false.
    Their replies include running, exitCode and, for a recognized agent, agent and status (working, ready or waitingForInput).
    For an agent in Heka’s native runtime, text sent without --enter is kept as a draft and --enter (or --key enter) sends the draft and the text as one chat message; nothing reaches the shell. --key escape or ctrl-c interrupts its turn, backspace, space and tab edit the draft, other keys are refused. terminal wait returns once its turn has ended (completed, failed or interrupted) or it asks for an approval, then, with --idle SECONDS, once the runtime has reported nothing for that long; --exit keeps its meaning. Its replies add native, turn (running, idle or awaitingApproval), outcome, turnError and approval. A slash command that the agent shows as a menu in its own interface (/skills, /mcp…) opens a panel in Heka’s Chat instead of starting a turn: the reply then adds panel, its title, and the user works in it from the app.
    terminal close stops the terminal’s processes and removes it. Without --force, it refuses while its agent is working. The current terminal closes itself after the reply.
    The current terminal can’t send to or wait for itself.
    agent create starts an agent on Heka’s native runtime, like the ones started from Chat: tools, approvals on the Mac and on paired devices, and the conversation in Chat. The runtime must be on for that agent in Settings; otherwise, use terminal create. --mode picks the agent’s mode, as in the Chat composer (Claude: default, acceptEdits, plan; Codex: readOnly, workspace; Copilot: interactive, plan, autopilot; OpenCode: its primary agents such as build and plan). The prompt after -- (or the standard input) is sent once the agent has started; the reply adds agent and sessionID. agent send, read, wait and close are the terminal commands of the same names: use the terminalID of the reply.
    worktree create --group puts the new worktree in that group of its project; a group given by name is created if it doesn’t exist.
    group create makes a worktree group in the project of --project, of the given worktrees, or the current one, and moves the given worktrees into it. If the project already has a group with that name, it is reused.
    A group given by name is looked up in the project of the given worktrees, or the current one; a group UUID is found in any project. A project’s main folder can’t be grouped.
    group delete removes only the group: its worktrees stay, outside any group. Replies include groupID.
    """) + browserHelp + automationHelp + CoordinationCommand.help

    static let browserHelp = String(localized: """

    heka browser open --url URL [--worktree UUID]
    heka browser list [--worktree UUID]
    heka browser navigate|reload|read|close --pane UUID [--url URL]
    heka browser screenshot --pane UUID --output FILE.png
    heka browser eval --pane UUID -- JAVASCRIPT
    Browser panes are Mac-only. heka browser commands address a pane by its UUID, whichever window shows it.
    browser open shows a page in a browser pane beside the terminals of the worktree (the pane is added to that worktree’s layout without changing which terminal or pane is selected or focused in any window; if no window shows that layout, it simply exists there until shown) and replies with its paneID. A bare localhost:3000 or example.com gets http or https; only http and https are opened, and localhost is the Mac’s own. The page loads only while the pane is shown: read, screenshot, eval and reload refuse a pane that isn’t, and navigate then keeps the address for when it is. read replies with the address, title, loading state and the visible text (20,000 characters at most). screenshot writes a PNG, which must be a .png file inside the current worktree. eval runs JavaScript as the body of an async function (use return to give a value, 30 seconds at most) and works only if the user turned on “Let agents run JavaScript in browser panes” in Settings. The browser belongs to this Mac: agents in a container environment cannot use heka browser, which refuses them.
    """)

    static let automationHelp = String(localized: """

    heka automation list
    heka automation create --name NAME [--project UUID] [--agent claude|codex|copilot|opencode] [--model MODEL] [--effort EFFORT] [--mode MODE] (--every 30m | --daily 03:00 | --weekly mon,fri@08:15 | --on pr-opened|check-failed|issue-label=LABEL) [--main-folder | --new-worktree [--branch auto/<name>-<date>]] [--catch-up] [--start-environment] [--disable] (-- PROMPT… | --stdin)
    heka automation update --automation NAME|UUID [any option of create, or --enable, --no-catch-up, --no-skip-permissions, --no-start-environment]
    heka automation run|history|delete --automation NAME|UUID [--limit N]
    An automation sends a prompt to an agent on a schedule or when an event happens in the project’s repository (polled from GitHub’s API with the sign-in of gh, or through glab, every few minutes while Heka is open). It runs in a new worktree per run (the default; the branch template needs <date>) or in the project’s main folder. --every takes minutes or a number followed by m, h or d (5 minutes to 7 days); times use the Mac’s time zone. A run that would start while the previous one is still going is skipped and recorded. Without --catch-up, a run missed while the Mac slept or Heka was closed is skipped. An automation never skips permission prompts when an agent creates it: --skip-permissions is refused, and only the user can turn it on in the automation’s editor in Heka. automation run starts a run now and replies once it has launched; automation history lists the latest runs, newest first, with outcome, error, worktreeID and terminalID (use terminal read or wait on it). Replies include automationID, automations and runs.
    """)

    static func run(arguments rawArguments: [String]) -> Int32 {
        if isHelp(rawArguments) {
            print(help)
            return 0
        }
        var format = AgentOutputFormat.json
        do {
            let environment = ProcessInfo.processInfo.environment
            let (arguments, chosenFormat) = try AgentOutputFormat.extract(from: rawArguments, environment: environment)
            format = chosenFormat
            if isHelp(arguments) {
                print(help)
                return 0
            }
            let directory = try instanceDirectory(environment: environment)
            var request = try parse(arguments, environment: environment, currentDirectory: FileManager.default.currentDirectoryPath)
            if takesStandardInput(request.action), request.text == nil, readsStandardInput(arguments) { request.text = try standardInput() }
            request.callerProcessID = getpid()
            let requestURL = directory.appendingPathComponent("\(request.id.uuidString).request")
            let responseURL = directory.appendingPathComponent("\(request.id.uuidString).response")
            defer { try? FileManager.default.removeItem(at: responseURL) }
            let changes = DispatchSemaphore(value: 0)
            let watcher = try? FileSystemWatcher(directory, queue: .global(qos: .userInitiated)) { _ in changes.signal() }
            defer { watcher?.cancel() }
            let recheck: DispatchTimeInterval = watcher == nil ? .milliseconds(50) : .seconds(1)
            try send(request, to: requestURL)
            let deadline = DispatchTime.now() + request.responseTimeout
            while DispatchTime.now() < deadline {
                if FileManager.default.fileExists(atPath: responseURL.path) {
                    let data = try BridgeMailbox.contents(of: responseURL, as: .response)
                    let response = try JSONDecoder().decode(BridgeResponse.self, from: data)
                    print(format.render(data))
                    return response.ok ? 0 : 1
                }
                if !FileManager.default.fileExists(atPath: directory.path) {
                    throw WorkspaceError(message: String(localized: "The app was closed before responding."))
                }
                _ = changes.wait(timeout: min(deadline, .now() + recheck))
            }
            throw WorkspaceError(message: String(localized: "Heka didn’t respond within \(Int(request.responseTimeout)) seconds. The operation may still be running; check heka list before trying again."))
        } catch {
            print(format.render(Data(failureOutput(error.localizedDescription).utf8)))
            return 1
        }
    }

    static func isHelp(_ arguments: [String]) -> Bool {
        arguments.isEmpty || arguments == ["--help"] || arguments == ["help"]
    }

    static func takesStandardInput(_ action: String) -> Bool {
        ["terminal.send", "agent.create", "automation.create", "automation.update"].contains(action) || CoordinationCommand.textActions.contains(action)
    }

    static func readsStandardInput(_ arguments: [String]) -> Bool {
        arguments.contains("--stdin")
    }

    static func failureOutput(_ message: String) -> String {
        let data = (try? JSONEncoder().encode(BridgeResponse(ok: false, message: message))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    private static func send(_ request: BridgeRequest, to file: URL) throws {
        do { try JSONEncoder().encode(request).write(to: file, options: .atomic) }
        catch { throw WorkspaceError(message: String(localized: "Couldn’t send the request to Heka: \(error.localizedDescription) If this command runs in a sandbox, run heka outside it.")) }
    }

    private static func standardInput() throws -> String {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) else {
            throw WorkspaceError(message: String(localized: "The standard input isn’t UTF-8 text."))
        }
        return withoutFinalLineBreak(text)
    }

    static func withoutFinalLineBreak(_ text: String) -> String {
        guard let last = text.last, last == "\n" || last == "\r\n" else { return text }
        return String(text.dropLast())
    }

    static func instanceDirectory(environment: [String: String]) throws -> URL {
        if let instance = environment["HEKA_INSTANCE"], FileManager.default.fileExists(atPath: instance) {
            return URL(fileURLWithPath: instance)
        }
        guard let published = runningInstance(in: WorkspaceDisk.instancesDirectory) else {
            throw WorkspaceError(message: String(localized: "Heka isn’t open. Launch the app, then try again."))
        }
        return published
    }

    static func runningInstance(in registry: URL) -> URL? {
        liveInstances(in: registry).max { creationDate(of: $0) < creationDate(of: $1) }
    }

    @discardableResult static func liveInstances(in registry: URL) -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey, .isDirectoryKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: registry, includingPropertiesForKeys: keys)) ?? []
        return entries.filter { entry in
            guard let pid = pid_t(entry.lastPathComponent) else { return false }
            guard isRunning(pid) else {
                try? FileManager.default.removeItem(at: entry)
                return false
            }
            return (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
    }

    static func isRunning(_ pid: pid_t) -> Bool {
        pid > 0 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    private static func creationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
    }

    static func parse(_ arguments: [String], environment: [String: String], currentDirectory: String? = nil) throws -> BridgeRequest {
        var request = BridgeRequest(id: UUID(), action: "", projectID: environment["HEKA_PROJECT_ID"].flatMap(UUID.init(uuidString:)),
                                    worktreeID: environment["HEKA_WORKTREE_ID"].flatMap(UUID.init(uuidString:)), command: [])
        request.directory = currentDirectory
        request.callerTerminalID = environment["HEKA_TERMINAL_ID"].flatMap(UUID.init(uuidString:))
        request.callerWorkspaceID = environment["HEKA_WORKSPACE_ID"].flatMap(UUID.init(uuidString:))
        if arguments == ["list"] { request.action = "list"; return request }
        if arguments.count == 3, arguments[0...1] == ["project", "add"] {
            request.action = "project.add"
            request.path = URL(fileURLWithPath: arguments[2], relativeTo: currentDirectory.map { URL(fileURLWithPath: $0, isDirectory: true) }).standardizedFileURL.path
            return request
        }
        if CoordinationCommand.handles(arguments) { return try CoordinationCommand.parse(arguments, into: request) }
        if arguments.count >= 2, ["send", "read", "wait", "close"].contains(arguments[1]), ["terminal", "agent"].contains(arguments[0]) {
            return try parseTerminalCommand(["terminal"] + arguments.dropFirst(), into: request)
        }
        if arguments.count >= 2, arguments[0...1] == ["agent", "create"] {
            return try parseAgentCreation(arguments, into: request)
        }
        if arguments.count >= 2, arguments[0] == "browser" {
            return try parseBrowserCommand(arguments, into: request)
        }
        if arguments.count >= 2, arguments[0] == "group", ["create", "add", "remove", "delete"].contains(arguments[1]) {
            return try parseGroupCommand(arguments, into: request)
        }
        if arguments.count >= 2, arguments[0] == "automation", ["list", "create", "update", "delete", "run", "history"].contains(arguments[1]) {
            return try parseAutomationCommand(arguments, into: request)
        }
        let commands = [["terminal", "create"], ["worktree", "create"], ["worktree", "delete"]]
        guard arguments.count >= 2, commands.contains(Array(arguments[0...1])) else {
            throw WorkspaceError(message: String(localized: "Unknown command. See heka --help."))
        }
        request.action = arguments[0] + "." + arguments[1]
        let isDeletion = request.action == "worktree.delete"
        let options = arguments.prefix { $0 != "--" }
        let explicitlyTargetsProject = options.contains("--project")
        if explicitlyTargetsProject || isDeletion { request.worktreeID = nil }
        if options.contains("--worktree") && !explicitlyTargetsProject { request.projectID = nil }
        var index = 2
        while index < arguments.count {
            let option = arguments[index]
            if option == "--" && !isDeletion { request.command = Array(arguments.dropFirst(index + 1)); break }
            if option == "--force" && isDeletion { request.force = true; index += 1; continue }
            if option == "--delete-branch" && isDeletion { request.deleteBranch = true; index += 1; continue }
            if option == "--force-branch" && isDeletion { request.forceBranch = true; index += 1; continue }
            guard index + 1 < arguments.count else { throw WorkspaceError(message: String(localized: "Missing value for \(option).")) }
            let value = arguments[index + 1]
            switch option {
            case "--name": request.name = value
            case "--branch": request.branch = value
            case "--group" where request.action == "worktree.create": request.group = try groupReference(value)
            case "--project":
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid project UUID.")) }
                request.projectID = id
            case "--worktree":
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid worktree UUID.")) }
                request.worktreeID = id
            default: throw WorkspaceError(message: String(localized: "Unknown option: \(option)"))
            }
            index += 2
        }
        if isDeletion {
            _ = try request.branchRemoval
            guard request.worktreeID != nil else {
                throw WorkspaceError(message: String(localized: "Specify the worktree to delete: --worktree UUID (see heka list)."))
            }
        }
        return request
    }

    private static func parseAgentCreation(_ arguments: [String], into base: BridgeRequest) throws -> BridgeRequest {
        var request = base
        request.action = "agent.create"
        let options = arguments.prefix { $0 != "--" }
        let explicitlyTargetsProject = options.contains("--project")
        if explicitlyTargetsProject { request.worktreeID = nil }
        if options.contains("--worktree") && !explicitlyTargetsProject { request.projectID = nil }
        var readsInput = false
        var index = 2
        while index < arguments.count {
            let option = arguments[index]
            if option == "--" {
                request.text = arguments.dropFirst(index + 1).joined(separator: " ")
                break
            }
            if option == "--stdin" { readsInput = true; index += 1; continue }
            guard index + 1 < arguments.count else { throw WorkspaceError(message: String(localized: "Missing value for \(option).")) }
            let value = arguments[index + 1]
            switch option {
            case "--agent":
                guard let agent = ConversationAgent.allCases.first(where: { $0.rawValue == value.lowercased() }) else {
                    if AgentCatalog.definition(id: value.lowercased()) != nil {
                        throw WorkspaceError(message: String(localized: "heka agent create only starts Heka’s native runtimes: claude, codex, copilot or opencode. For \(value), run it in a terminal with heka terminal create -- \(value)."))
                    }
                    throw WorkspaceError(message: String(localized: "Unknown agent: \(value). Use claude, codex, copilot or opencode."))
                }
                request.agent = agent
            case "--name": request.name = value
            case "--model": request.model = value
            case "--effort": request.effort = value
            case "--mode": request.mode = value
            case "--project":
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid project UUID.")) }
                request.projectID = id
            case "--worktree":
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid worktree UUID.")) }
                request.worktreeID = id
            default: throw WorkspaceError(message: String(localized: "Unknown option: \(option)"))
            }
            index += 2
        }
        guard request.agent != nil else {
            throw WorkspaceError(message: String(localized: "Specify the agent: --agent claude, codex, copilot or opencode."))
        }
        if readsInput, request.text != nil {
            throw WorkspaceError(message: String(localized: "Use either --stdin or text after --, not both."))
        }
        return request
    }

    private static func parseAutomationCommand(_ arguments: [String], into base: BridgeRequest) throws -> BridgeRequest {
        var request = base
        request.action = "automation." + arguments[1]
        request.worktreeID = nil
        if arguments[1] == "update" { request.projectID = nil }
        var command = AutomationCommand()
        var readsInput = false
        let flags: [String: (inout AutomationCommand) -> Void] = [
            "--enable": { $0.isEnabled = true }, "--disable": { $0.isEnabled = false },
            "--main-folder": { $0.usesWorktree = false }, "--new-worktree": { $0.usesWorktree = true },
            "--catch-up": { $0.catchesUp = true }, "--no-catch-up": { $0.catchesUp = false },
            "--no-skip-permissions": { $0.skipsPermissions = false },
            "--start-environment": { $0.startsEnvironment = true }, "--no-start-environment": { $0.startsEnvironment = false },
        ]
        let allowed: [String: Set<String>] = [
            "list": [], "delete": ["--automation"], "run": ["--automation"], "history": ["--automation", "--limit"],
            "create": ["--name", "--project", "--agent", "--model", "--effort", "--mode", "--branch", "--every", "--daily", "--weekly", "--on", "--stdin"],
            "update": ["--automation", "--name", "--project", "--agent", "--model", "--effort", "--mode", "--branch", "--every", "--daily", "--weekly", "--on", "--stdin"],
        ]
        var index = 2
        while index < arguments.count {
            let option = arguments[index]
            if option == "--", ["create", "update"].contains(arguments[1]) {
                request.text = arguments.dropFirst(index + 1).joined(separator: " ")
                break
            }
            if option == "--stdin", allowed[arguments[1]]?.contains(option) == true { readsInput = true; index += 1; continue }
            if option == "--skip-permissions" { throw AutomationCommand.skipPermissionsRefusal }
            if let flag = flags[option], ["create", "update"].contains(arguments[1]) {
                flag(&command)
                index += 1
                continue
            }
            guard allowed[arguments[1]]?.contains(option) == true else { throw WorkspaceError(message: String(localized: "Unknown option: \(option)")) }
            guard index + 1 < arguments.count else { throw WorkspaceError(message: String(localized: "Missing value for \(option).")) }
            let value = arguments[index + 1]
            switch option {
            case "--automation": command.reference = value
            case "--name": command.name = value
            case "--project":
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid project UUID.")) }
                request.projectID = id
            case "--agent":
                guard let agent = ConversationAgent.allCases.first(where: { $0.rawValue == value.lowercased() }) else {
                    throw WorkspaceError(message: String(localized: "Unknown agent: \(value). Use claude, codex, copilot or opencode."))
                }
                command.agent = agent
            case "--model": command.model = value
            case "--effort": command.effort = value
            case "--mode": command.mode = value
            case "--branch": command.branch = value; command.usesWorktree = true
            case "--every": command.every = value
            case "--daily": command.daily = value
            case "--weekly": command.weekly = value
            case "--on": command.event = value
            case "--limit":
                guard let limit = Int(value) else { throw WorkspaceError(message: String(localized: "--limit must be a whole number from 1 to \(AutomationRun.historyLimit).")) }
                command.limit = limit
            default: throw WorkspaceError(message: String(localized: "Unknown option: \(option)"))
            }
            index += 2
        }
        try command.validate()
        if readsInput, request.text != nil { throw WorkspaceError(message: String(localized: "Use either --stdin or text after --, not both.")) }
        if ["update", "delete", "run", "history"].contains(arguments[1]), command.reference?.isEmpty ?? true {
            throw WorkspaceError(message: String(localized: "Specify the automation: --automation NAME or UUID (see heka automation list)."))
        }
        if arguments[1] == "create" {
            guard !(command.name?.isEmpty ?? true) else { throw WorkspaceError(message: String(localized: "A name is required: --name NAME.")) }
            guard try command.trigger() != nil else {
                throw WorkspaceError(message: String(localized: "Choose when it runs: --every 30m, --daily 03:00, --weekly mon,fri@08:15 or --on pr-opened."))
            }
            guard readsInput || !(request.text?.isEmpty ?? true) else {
                throw WorkspaceError(message: String(localized: "The prompt is required: text after -- or --stdin."))
            }
        }
        request.automation = command
        return request
    }

    private static func parseGroupCommand(_ arguments: [String], into base: BridgeRequest) throws -> BridgeRequest {
        var request = base
        request.action = "group." + arguments[1]
        request.worktreeID = nil
        var explicitlyTargetsProject = false
        var index = 2
        while index < arguments.count {
            let option = arguments[index]
            guard index + 1 < arguments.count else { throw WorkspaceError(message: String(localized: "Missing value for \(option).")) }
            let value = arguments[index + 1]
            switch (request.action, option) {
            case ("group.create", "--name"): request.name = value
            case ("group.create", "--project"):
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid project UUID.")) }
                request.projectID = id
                explicitlyTargetsProject = true
            case ("group.create", "--worktree"), ("group.add", "--worktree"), ("group.remove", "--worktree"):
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid worktree UUID.")) }
                request.worktreeIDs = (request.worktreeIDs ?? []) + [id]
            case ("group.add", "--group"), ("group.remove", "--group"), ("group.delete", "--group"): request.group = try groupReference(value)
            default: throw WorkspaceError(message: String(localized: "Unknown option: \(option)"))
            }
            index += 2
        }
        if request.worktreeIDs != nil, !explicitlyTargetsProject { request.projectID = nil }
        if request.action == "group.create" {
            guard !(request.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) else {
                throw WorkspaceError(message: String(localized: "A group name is required: --name NAME."))
            }
        } else if request.group == nil {
            throw WorkspaceError(message: String(localized: "Specify the group: --group UUID or NAME (see heka list)."))
        }
        if ["group.add", "group.remove"].contains(request.action), request.worktreeIDs == nil {
            throw WorkspaceError(message: String(localized: "Specify the worktrees: --worktree UUID (see heka list)."))
        }
        return request
    }

    private static func parseBrowserCommand(_ arguments: [String], into base: BridgeRequest) throws -> BridgeRequest {
        let commands = ["open", "list", "navigate", "reload", "read", "screenshot", "eval", "close"]
        guard commands.contains(arguments[1]) else { throw WorkspaceError(message: String(localized: "Unknown command. See heka --help.")) }
        var request = base
        request.action = "browser." + arguments[1]
        if arguments.prefix(while: { $0 != "--" }).contains("--worktree") { request.projectID = nil }
        var index = 2
        while index < arguments.count {
            let option = arguments[index]
            if option == "--", request.action == "browser.eval" {
                request.text = arguments.dropFirst(index + 1).joined(separator: " ")
                break
            }
            guard index + 1 < arguments.count else { throw WorkspaceError(message: String(localized: "Missing value for \(option).")) }
            let value = arguments[index + 1]
            switch option {
            case "--url" where ["browser.open", "browser.navigate"].contains(request.action):
                request.url = try WebAddress.normalize(value).absoluteString
            case "--pane" where !["browser.open", "browser.list"].contains(request.action):
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid pane UUID.")) }
                request.paneID = id
            case "--worktree" where ["browser.open", "browser.list"].contains(request.action):
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid worktree UUID.")) }
                request.worktreeID = id
            case "--output" where request.action == "browser.screenshot":
                request.path = URL(fileURLWithPath: value, relativeTo: base.directory.map { URL(fileURLWithPath: $0, isDirectory: true) }).standardizedFileURL.path
            default: throw WorkspaceError(message: String(localized: "Unknown option: \(option)"))
            }
            index += 2
        }
        if !["browser.open", "browser.list"].contains(request.action), request.paneID == nil {
            throw WorkspaceError(message: String(localized: "Specify the pane: --pane UUID (see heka browser list)."))
        }
        switch request.action {
        case "browser.open" where request.url == nil, "browser.navigate" where request.url == nil:
            throw WorkspaceError(message: String(localized: "Specify the address: --url localhost:3000."))
        case "browser.screenshot" where request.path == nil:
            throw WorkspaceError(message: String(localized: "Specify the file: --output FILE.png."))
        case "browser.eval" where request.text?.isEmpty ?? true:
            throw WorkspaceError(message: String(localized: "Nothing to run: add the JavaScript after --."))
        default: break
        }
        return request
    }

    private static func groupReference(_ value: String) throws -> String {
        let reference = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reference.isEmpty else { throw WorkspaceError(message: String(localized: "--group needs a group UUID or name.")) }
        return reference
    }

    private static func parseTerminalCommand(_ arguments: [String], into base: BridgeRequest) throws -> BridgeRequest {
        var request = base
        request.action = "terminal." + arguments[1]
        request.projectID = nil
        request.worktreeID = nil
        var readsInput = false
        var index = 2
        while index < arguments.count {
            let option = arguments[index]
            switch (request.action, option) {
            case ("terminal.send", "--"):
                request.text = arguments.dropFirst(index + 1).joined(separator: " ")
                index = arguments.count
                continue
            case ("terminal.send", "--enter"): request.pressesEnter = true; index += 1; continue
            case ("terminal.send", "--stdin"): readsInput = true; index += 1; continue
            case ("terminal.wait", "--exit"): request.waitsForExit = true; index += 1; continue
            case ("terminal.read", "--reply"): request.reply = true; index += 1; continue
            case ("terminal.close", "--force"): request.force = true; index += 1; continue
            default: break
            }
            guard index + 1 < arguments.count else { throw WorkspaceError(message: String(localized: "Missing value for \(option).")) }
            let value = arguments[index + 1]
            switch (request.action, option) {
            case (_, "--terminal"):
                guard let id = UUID(uuidString: value) else { throw WorkspaceError(message: String(localized: "Invalid terminal UUID.")) }
                request.terminalID = id
            case ("terminal.read", "--lines"):
                guard let lines = Int(value) else { throw BridgeRequest.invalidLines }
                request.lines = lines
            case ("terminal.read", "--messages"):
                guard let count = Int(value) else { throw BridgeRequest.invalidMessages }
                request.messages = count
            case ("terminal.send", "--key"):
                guard TerminalKey(name: value) != nil else { throw BridgeRequest.unknownKey(value) }
                request.keys = (request.keys ?? []) + [value]
            case ("terminal.wait", "--idle"):
                request.idleSeconds = try seconds(value, option: option)
            case ("terminal.wait", "--timeout"):
                request.timeoutSeconds = try seconds(value, option: option)
            default: throw WorkspaceError(message: String(localized: "Unknown option: \(option)"))
            }
            index += 2
        }
        guard let target = request.terminalID else {
            throw WorkspaceError(message: String(localized: "Specify the terminal: --terminal UUID (see heka list)."))
        }
        if request.keys != nil, request.text != nil || readsInput || request.pressesEnter == true {
            throw WorkspaceError(message: String(localized: "--key can’t be combined with text, --stdin or --enter. Send them in separate commands, or add --key enter."))
        }
        try request.validate()
        if readsInput, request.text != nil {
            throw WorkspaceError(message: String(localized: "Use either --stdin or text after --, not both."))
        }
        if request.action == "terminal.send", !readsInput, request.text?.isEmpty ?? true, request.pressesEnter != true, request.keys == nil {
            throw WorkspaceError(message: String(localized: "Nothing to send: add the text after --, --stdin, --enter or --key."))
        }
        if target == request.callerTerminalID, ["terminal.send", "terminal.wait"].contains(request.action) {
            throw WorkspaceError(message: String(localized: "This is the current terminal. Pass the UUID of another terminal."))
        }
        return request
    }

    private static func seconds(_ value: String, option: String) throws -> Double {
        guard let seconds = Double(value) else { throw BridgeRequest.invalidSeconds(option: option) }
        return seconds
    }
}

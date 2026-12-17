import Foundation

enum AgentCatalogTests {
    struct FakeProcesses: ProcessTable {
        var names: [Int32: String] = [:]
        var arguments: [Int32: [String]] = [:]
        var tree: [Int32: [Int32]] = [:]

        var pathMap: EnvironmentPathMap { .identity }
        func children(of pid: Int32) -> [Int32] { tree[pid] ?? [] }
        func name(of pid: Int32) -> String? { names[pid] }
        func commandLine(of pid: Int32, includingEnvironment: Bool) -> ProcessCommandLine { ProcessCommandLine(arguments: arguments[pid] ?? []) }
        func startDate(of pid: Int32) -> Date? { Date(timeIntervalSince1970: 1_000) }
        func openFiles(of pid: Int32) -> [String] { [] }
        func directory(of pid: Int32) -> String? { "/work" }
        func processGroup(of pid: Int32) -> Int32? { pid }
        func foregroundGroup(ofTerminalOf pid: Int32) -> Int32? { nil }
        func isRunning(_ pid: Int32) -> Bool { names[pid] != nil }
    }

    static func run() throws {
        try catalog()
        try matching()
        try decoding()
        try commands()
        try customAgents()
        try launches()
        try detection()
        try benchmark()
    }

    private static func catalog() throws {
        let require = CoreTests.require
        let agents = AgentCatalog.agents
        try require(Set(agents.map(\.id)).count == agents.count, "Catalog ids are unique")
        let executables = agents.flatMap(\.executables)
        try require(Set(executables).count == executables.count, "Catalog executables are unique")
        try require(agents.allSatisfy { !$0.name.isEmpty && !$0.command.isEmpty && !$0.executables.isEmpty && $0.executables.contains($0.launcher) },
                    "Every catalog agent has a name, a command and its launcher among its executables")
        try require(agents.allSatisfy { agent in
            [agent.resumeCommand, agent.promptCommand].compactMap { $0 }.allSatisfy { $0.first == agent.launcher && $0.count > 1 }
        }, "Resume and prompt commands start with the launcher and add arguments")
        try require(agents.allSatisfy { $0.promptCommand.map(AgentDefinition.hasOnePlaceholder) ?? true }, "A prompt command has exactly one placeholder")
        try require(agents.allSatisfy { $0.website?.hasPrefix("https://") == true }, "Every catalog agent has a website")
        try require(agents.allSatisfy { ConversationAgent(rawValue: $0.id) == nil && !$0.isCustom }, "Catalog ids never shadow the integrated agents")
        try require(Set(executables).isDisjoint(with: ConversationAgent.allCases.map(\.rawValue) + Array(AgentDefinition.sharedLaunchers)),
                    "No catalog executable is an integrated agent or a shared launcher")
        print("PASS agent catalog is valid (\(agents.count) agents)")
    }

    private static func matching() throws {
        let require = CoreTests.require
        let matcher = AgentMatcher.catalog
        try require(matcher.agent(named: ["gemini"], arguments: ["gemini"])?.id == "gemini"
                    && matcher.agent(named: ["node", "gemini"], arguments: ["node", "/usr/lib/gemini"])?.id == "gemini"
                    && matcher.agent(named: ["zsh"], arguments: ["zsh"]) == nil, "Match a catalog agent by process name, also behind a script host")
        try require(matcher.agent(named: ["acli"], arguments: ["acli", "jira"]) == nil
                    && matcher.agent(named: ["acli"], arguments: ["acli", "rovodev", "run"])?.id == "rovo-dev",
                    "Rovo Dev is only recognized behind acli rovodev")
        try require(["pi", "amp", "cn", "cmd"].allSatisfy { matcher.agent(named: [$0], arguments: [$0]) == nil && matcher.agent(named: [$0], arguments: [$0, "--help"]) == nil },
                    "A short executable name alone does not label a process as an agent")
        try require(matcher.agent(named: ["node", "pi"], arguments: ["node", "/usr/lib/node_modules/@mariozechner/pi-coding-agent/dist/cli.js"])?.id == "pi"
                    && matcher.agent(named: ["amp"], arguments: ["amp"], executablePath: "/Users/me/.amp/bin/amp")?.id == "amp"
                    && matcher.agent(named: ["cn"], arguments: ["cn"], executablePath: "/usr/lib/node_modules/@continuedev/cli/bin/cn")?.id == "continue"
                    && matcher.agent(named: ["cmd"], arguments: ["cmd", "command-code"])?.id == "command-code"
                    && matcher.agent(named: ["command-code"], arguments: ["command-code"])?.id == "command-code",
                    "A package name or install location proves a short executable, and a long name needs no proof")
        try require(matcher.agent(named: ["pi"], arguments: ["pi", "/home/me/pi-calculator/run"]) == nil
                    && matcher.agent(named: ["cmd"], arguments: ["cmd", "/c", "dir"]) == nil
                    && AgentMatcher(custom: [AgentDefinition(id: "custom.2", name: "Pi", executables: ["pi"], command: ["pi"])]).agent(named: ["pi"], arguments: ["pi"])?.id == "custom.2",
                    "Look-alike processes stay plain, a custom agent chosen by the user is trusted")
        try require(matcher.agent(named: ["goose"], arguments: ["goose", "up"]) == nil && matcher.agent(named: ["goose"], arguments: ["goose", "-dir", "db", "status"]) == nil
                    && matcher.agent(named: ["goose"], arguments: ["goose"])?.id == "goose" && matcher.agent(named: ["goose"], arguments: ["goose", "session"])?.id == "goose"
                    && matcher.agent(named: ["hermes"], arguments: ["hermes", "app.js"]) == nil && matcher.agent(named: ["hermes"], arguments: ["hermes", "chat"])?.id == "hermes",
                    "The database migration tool goose and the Hermes JavaScript engine are not agents")
        let mine = AgentDefinition(id: "custom.1", name: "Mine", executables: ["gemini"], command: ["gemini"])
        try require(AgentMatcher(custom: [mine]).agent(named: ["gemini"], arguments: [])?.id == "custom.1", "A custom agent wins over the catalog")
        try require(AgentProcess.launcherNames(processName: "node", arguments: ["node", "/x/bin/qwen"]) == ["node", "node", "qwen"]
                    && AgentProcess.agent(processName: "claude", arguments: ["claude"]) == .claude, "Script hosts expose the script name")
        print("PASS agent matcher")
    }

    private static func decoding() throws {
        let require = CoreTests.require
        let decoder = JSONDecoder()
        let unknown = try decoder.decode(TerminalAgent.self, from: Data(#""brand-new-agent""#.utf8))
        try require(unknown.generic?.id == "brand-new-agent" && unknown.title == "brand-new-agent", "An unknown id decodes as a generic agent named after its id")
        let claude = try decoder.decode(TerminalAgent.self, from: Data(#""claude""#.utf8))
        let amp = try decoder.decode(TerminalAgent.self, from: Data(#""amp""#.utf8))
        try require(claude == .claude && amp.title == "Amp", "Integrated and catalog ids decode to their agent")
        let custom = try decoder.decode(TerminalAgent.self, from: Data(#"{"id":"custom.1","name":"Mine"}"#.utf8))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let encoded = try encoder.encode([TerminalAgent.claude, TerminalAgent(id: "amp"), custom])
        let roundTrip = try decoder.decode([TerminalAgent].self, from: encoded)
        try require(String(decoding: encoded, as: UTF8.self) == #"["claude","amp",{"id":"custom.1","name":"Mine"}]"# && roundTrip == [.claude, amp, custom],
                    "Agents round-trip as ids, or objects for custom agents")
        let huge = try decoder.decode(TerminalAgent.self, from: Data(("\"" + String(repeating: "x", count: 5_000) + "\"").utf8))
        try require(huge.id.count == GenericAgent.maximumIDLength, "A huge id from a companion is truncated")
        try require(GenericAgent(id: "gemini", name: "Gemini CLI").monogram == "GC" && GenericAgent(id: "amp", name: "Amp").monogram == "Am"
                    && GenericAgent(id: "a", name: "!!!").monogram == "?" && GenericAgent(id: "amp", name: "Amp").colorIndex == GenericAgent(id: "amp", name: "Other").colorIndex,
                    "Monograms and colors are stable")
        print("PASS terminal agents decode safely")
    }

    private static func commands() throws {
        let require = CoreTests.require
        let gemini = AgentCatalog.definition(id: "gemini")!
        let prompt = "Fix it's \"bug\" $(rm -rf ~) `x`; \n done"
        let words = gemini.promptCommand(prompt)
        try require(words == ["gemini", "-i", prompt], "The prompt becomes one argument")
        try require(ShellWords.split(ShellWords.line(words!)) == words, "A quoted prompt is read back as the same words")
        try require(ShellWords.line(["a b", "c'd", "", "plain-1.2"]) == #"'a b' 'c'\''d' '' plain-1.2"#, "Quote only what needs it")
        try require(ShellWords.split(#"my-agent --flag "two words" 'single \n' esc\ aped"#) == ["my-agent", "--flag", "two words", #"single \n"#, "esc aped"]
                    && ShellWords.split("a \"open") == nil && ShellWords.split("   ") == [], "Split shell words, refusing an open quote")
        let homed = AgentDefinition(id: "custom.3", name: "Homed", executables: ["tool"], command: ["~/bin/tool", "--x"], promptCommand: ["~/bin/tool", "{prompt}"])
        try require(homed.launchCommand == ["~/bin/tool", "--x"] && homed.promptCommand("p") == ["~/bin/tool", "p"],
                    "A launcher in the home folder stays unexpanded until the terminal knows its environment")
        try require(AgentDefinition.expandingHome(homed.launchCommand, home: "/Users/me") == ["/Users/me/bin/tool", "--x"]
                    && AgentDefinition.expandingHome(homed.launchCommand, home: EnvironmentPathMap.containerHome).first?.hasPrefix(EnvironmentPathMap.containerHome + "/bin") == true,
                    "The home of the environment that runs the terminal is used, the container's in a container")
        try require(ShellWords.split(#"a "x\dy" "q\"r" "c\\d""#) == ["a", #"x\dy"#, #"q"r"#, #"c\d"#], "Inside double quotes a backslash only escapes $, backtick, quote and backslash")
        var running = AgentLaunch()
        running = running.running(.generic(AgentCatalog.definition(id: "amp")!.reference))
        try require(running.generic == nil && running.running(.generic(AgentCatalog.definition(id: "gemini")!.reference)).generic?.id == "gemini",
                    "A running agent that takes no prompt is not offered as the target of a new terminal")
        let mine = AgentDefinition(id: "custom.4", name: "Mine", executables: ["mine"], command: ["mine"], promptCommand: ["mine", "{prompt}"])
        try require(AgentLaunch().running(.generic(mine.reference), custom: [mine]).generic == mine, "A running custom agent is the target of a new terminal too")
        var geminiDefault = AgentLaunch()
        geminiDefault.choose("gemini", among: [AgentCatalog.definition(id: "gemini")!])
        try require(geminiDefault.draftingAgent(among: [.codex]) == .codex && geminiDefault.draftingAgent(among: [.claude]) == .claude
                    && AgentLaunch().draftingAgent(among: [.codex]) == .claude && geminiDefault.draftingAgent(among: []) == .claude,
                    "A reply drafted with AI uses an integrated agent even when the default one is another agent")
        try require(AgentCatalog.definition(id: "amp")!.promptCommand("x") == nil && !AgentCatalog.definition(id: "amp")!.acceptsPrompt, "An agent without prompt form refuses one")
        let sneaky = AgentDefinition(id: "x", name: "x", executables: ["x"], command: ["x"], promptCommand: ["x", "{prompt}"])
        try require(sneaky.promptCommand("{prompt} {prompt}") == ["x", "{prompt} {prompt}"], "A placeholder inside the prompt is not expanded again")
        let lookup = AgentLookup.script(for: ["claude", "amp", "amp", "my agent", ""])
        try require(lookup == "for name in claude amp 'my agent'; do command -v \"$name\" >/dev/null 2>&1 && printf '%s\\n' \"$name\"; done; true",
                    "One shell command looks every executable up")
        let bin = FileManager.default.temporaryDirectory.appendingPathComponent("heka-lookup-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: bin) }
        let proven = bin.appendingPathComponent("node_modules/@sourcegraph/amp/bin"), plainBin = bin.appendingPathComponent("path")
        for folder in [proven, plainBin] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        func tool(_ name: String, in folder: URL, exit status: Int = 0) throws {
            let file = folder.appendingPathComponent(name)
            try "#!/bin/sh\nexit \(status)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        func installedNames(_ probes: [AgentLookup.Probe], path: [URL], home: URL = bin) throws -> Set<String> {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", AgentLookup.script(for: [], probes: probes)]
            process.environment = ["PATH": path.map(\.path).joined(separator: ":") + ":/usr/bin:/bin", "HOME": home.path]
            process.standardOutput = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return AgentLookup.installed(in: String(decoding: data, as: UTF8.self))
        }
        let ampProbe = AgentLookup.probe(for: AgentCatalog.definition(id: "amp")!, home: bin.path)
        let vibeProbe = AgentLookup.probe(for: AgentCatalog.definition(id: "mistral-vibe")!, home: bin.path)
        let rovoProbe = AgentLookup.probe(for: AgentCatalog.definition(id: "rovo-dev")!, home: bin.path)
        try tool("amp", in: plainBin); try tool("vibe", in: plainBin)
        let founda = try installedNames([ampProbe, vibeProbe], path: [plainBin])
        try require(founda.isEmpty, "A bare amp or vibe on the PATH is not the agent")
        try tool("amp", in: proven)
        try FileManager.default.createDirectory(at: bin.appendingPathComponent(".vibe"), withIntermediateDirectories: true)
        let foundb = try installedNames([ampProbe, vibeProbe], path: [proven])
        try require(foundb == ["amp", "vibe"], "Evidence in the real path, or the agent's own folder, proves the agent")
        try tool("acli", in: plainBin, exit: 1)
        let foundc = try installedNames([rovoProbe], path: [plainBin])
        try require(foundc.isEmpty, "acli without rovodev is not Rovo Dev")
        try tool("acli", in: plainBin)
        let foundd = try installedNames([rovoProbe], path: [plainBin])
        try require(foundd == ["acli rovodev"], "acli that runs rovodev is Rovo Dev")
        try require(AgentLookup.name(of: "~/bin/x", home: "/Users/me") == "/Users/me/bin/x" && AgentLookup.name(of: "amp") == "amp", "A launcher in the home folder is looked up by its full path")
        try require(AgentLookup.installed(in: "claude\n amp \r\n\n") == ["claude", "amp"], "Read the installed executables")
        let screen = ["Action Required: run it?"]
        try require(AgentStatus(screen: screen, lastOutput: .distantPast) == .ready
                    && AgentStatus(screen: screen, lastOutput: .distantPast, additionalPrompts: ["Action Required:"]) == .waitingForInput
                    && AgentStatus(screen: [], lastOutput: .now) == .working, "Catalog approval prompts mark the agent as waiting")
        print("PASS agent commands and quoting")
    }

    private static func customAgents() throws {
        let require = CoreTests.require
        var form = CustomAgentForm()
        func failure(_ form: CustomAgentForm, among others: [AgentDefinition] = []) -> CustomAgentForm.Failure? {
            do { _ = try form.definition(among: others) } catch { return error as? CustomAgentForm.Failure }
            return nil
        }
        try require(failure(form) == .missingName, "A custom agent needs a name")
        form.name = "  My Agent "
        try require(failure(form) == .missingCommand, "A custom agent needs a command")
        form.command = "my-agent \"open"
        try require(failure(form) == .unbalancedQuotes("Command"), "An open quote is reported")
        form.command = "node server.js"
        try require(failure(form) == .sharedLauncher("node"), "A shared launcher cannot identify an agent")
        form.command = "~/bin/my-agent --verbose"
        form.promptCommand = "my-agent --verbose"
        try require(failure(form) == .missingPlaceholder, "A prompt form needs the placeholder")
        form.promptCommand = "my-agent {prompt} {prompt}"
        try require(failure(form) == .missingPlaceholder, "A prompt form needs it exactly once")
        form.promptCommand = "my-agent --ask={prompt}"
        form.resumeCommand = "my-agent --continue"
        let definition = try form.definition(among: [])
        try require(definition.name == "My Agent" && definition.executables == ["my-agent"] && definition.command == ["~/bin/my-agent", "--verbose"]
                    && definition.resumeCommand == ["my-agent", "--continue"] && definition.promptCommand("hi") == ["my-agent", "--ask=hi"]
                    && definition.isUsableCustomAgent && definition.isCustom, "A valid form becomes a custom definition")
        let other = CustomAgentForm()
        var again = other
        again.name = "my agent"
        again.command = "other"
        try require(failure(again, among: [definition]) == .nameTaken, "Names are unique, ignoring case")
        again.name = "Another"
        again.command = "my-agent"
        try require(failure(again, among: [definition]) == .executableTaken("my-agent") && failure(form, among: [definition]) == nil, "Executables are unique, and editing keeps its own")
        try require(CustomAgentForm(editing: definition).command == "~/bin/my-agent --verbose" && ShellWords.line(["~/a b", "~x"], expandingHome: true) == "~/'a b' '~x'",
                    "Editing shows the command again")
        let reopened = CustomAgentForm(editing: definition)
        try require(reopened.promptCommand == "my-agent --ask={prompt}" && reopened.resumeCommand == "my-agent --continue", "A reopened prompt form shows its placeholder unquoted")
        var control = form
        control.command = "my-agent \u{7}"
        try require(failure(control) == .unsafeWord, "Control characters are refused")
        var broken = definition
        broken.executables = ["other"]
        try require(!broken.isUsableCustomAgent && !AgentCatalog.agents[0].isCustom, "A saved definition whose executable doesn't match is dropped")
        let saved = try JSONEncoder().encode([definition, broken])
        let restored = try JSONDecoder().decode([AgentDefinition].self, from: saved).filter(\.isUsableCustomAgent)
        try require(restored == [definition], "Invalid saved custom agents are filtered out")
        print("PASS custom agent validation")
    }

    private static func launches() throws {
        let require = CoreTests.require
        var launch = AgentLaunch()
        launch.onNewTerminal = true
        let claudeCommand = launch.command(on: .newTerminal)
        let pi = AgentCatalog.definition(id: "pi")!
        launch.choose("pi", among: [pi])
        try require(launch.generic == pi && launch.title == "Pi" && launch.integratedAgent == nil && launch.terminalAgent == .generic(pi.reference)
                    && launch.command(on: .newTerminal) == ["pi"] && launch.command(prompt: "go") == ["pi", "go"] && launch.previewCommand == "pi",
                    "A generic default agent launches its own commands")
        launch.choose("amp", among: [pi])
        try require(launch.choiceID == "pi", "An unknown choice is ignored")
        launch.choose("codex", among: [pi])
        try require(launch.generic == nil && launch.agent == .codex && launch.integratedAgent == .codex && launch.command(on: .newTerminal) == ["codex"]
                    && claudeCommand == ["claude"], "Choosing an integrated agent clears the generic one")
        try require(launch.choices(among: [.claude], generic: [pi, AgentCatalog.definition(id: "amp")!]).map(\.id) == ["codex", "claude", "pi"],
                    "Choices list the installed agents that take a prompt, and keep the current one")
        launch.choose("pi", among: [pi])
        let saved = try JSONEncoder().encode(launch)
        let reloaded = try JSONDecoder().decode(AgentLaunch.self, from: saved)
        try require(reloaded == launch, "A generic launch round-trips")
        let stale = Data(#"{"agent":"claude","generic":{"id":"pi","name":"Old","executables":["old"],"command":["old"],"approvalPrompts":[]}}"#.utf8)
        let refreshed = try JSONDecoder().decode(AgentLaunch.self, from: stale)
        try require(refreshed.generic == pi, "A catalog agent is read again from the catalog")
        let gone = Data(#"{"agent":"codex","generic":{"id":"retired","name":"Gone","executables":["gone"],"command":["gone"],"approvalPrompts":[]}}"#.utf8)
        let decoded = try JSONDecoder().decode(AgentLaunch.self, from: gone)
        try require(decoded.generic == nil && decoded.agent == .codex, "An unknown agent falls back to the integrated one")
        let request = AgentRequest.reviewFix(prompt: "Fix it", launch: launch)
        try require(request.launch(from: AgentLaunch()).generic == pi && AgentRequest.commit.launch(from: launch) == launch, "A review fix keeps the agent chosen in its sheet")
        print("PASS generic agents as the default agent")
    }

    private static func detection() throws {
        let require = CoreTests.require
        var table = FakeProcesses()
        table.names = [1: "zsh", 2: "node", 3: "gemini-helper", 4: "tool"]
        table.arguments = [1: ["zsh"], 2: ["node", "/usr/local/lib/node_modules/gemini"], 4: ["tool"]]
        table.tree = [1: [4, 2], 2: [3]]
        let found = AgentProcess.detect(under: 1, fallbackDirectory: "/", matcher: .catalog, table: table)
        try require(found == .generic(AgentCatalog.definition(id: "gemini")!), "Find a generic agent in the process tree")
        try require(AgentProcess.detect(under: 1, fallbackDirectory: "/", matcher: .none, table: table) == nil
                    && AgentProcess.find(under: 1, fallbackDirectory: "/", table: table) == nil, "Without a matcher, only the integrated agents are found")
        var deep = table
        deep.names[2] = "claude"
        deep.arguments[2] = ["claude"]
        deep.names[3] = "gemini"
        deep.arguments[3] = ["gemini"]
        guard case .integrated(let process)? = AgentProcess.detect(under: 1, fallbackDirectory: "/", matcher: .catalog, table: deep) else {
            throw WorkspaceError(message: "FAIL: an integrated agent is found before the generic agent it started")
        }
        try require(process.agent == .claude, "The first agent of the tree wins, integrated or generic")
        print("PASS generic agent detection")
    }

    private static func benchmark() throws {
        let require = CoreTests.require
        var table = FakeProcesses()
        let hosts = ["zsh", "node", "python3", "login", "tmux", "ssh", "vim", "git"]
        for pid in Int32(1)...1_000 {
            table.names[pid] = hosts[Int(pid) % hosts.count]
            table.arguments[pid] = [hosts[Int(pid) % hosts.count], "/opt/tools/script-\(pid).js"]
        }
        table.tree[1] = Array(2...1_000)
        let start = ContinuousClock.now
        let rounds = 100
        var hits = 0
        for _ in 0..<rounds {
            for pid in Int32(1)...1_000 {
                let launchers = AgentProcess.launcherNames(processName: table.names[pid], arguments: table.arguments[pid] ?? [])
                if AgentMatcher.catalog.agent(named: launchers, arguments: table.arguments[pid] ?? []) != nil { hits += 1 }
            }
        }
        let elapsed = start.duration(to: .now)
        let perScan = elapsed / rounds
        try require(hits == 0 && perScan < .milliseconds(25), "Match 1,000 processes against the full catalog in under 25 ms (took \(perScan))")
        print("PASS matcher benchmark: 1,000 processes x \(AgentCatalog.agents.count) catalog agents in \(perScan) per scan")
    }
}

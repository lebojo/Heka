import Foundation

enum JumpTests {
    static func run() throws {
        try matcher()
        try index()
        try benchmark()
        print("PASS Jump Anywhere matching, ordering and benchmark")
    }

    private static func score(_ query: String, _ text: String) -> Int? {
        var matcher = FuzzyMatcher(query: query)
        return matcher.score(FuzzyText(text))
    }

    private static func matcher() throws {
        try CoreTests.require(score("hk", "Heka") != nil && score("kh", "Heka") == nil && score("hekaa", "Heka") == nil,
                              "Fuzzy matching needs every letter in order")
        try CoreTests.require(score("ELEVE", "élève") != nil && score("eleve", "ÉLÈVE") != nil && score("naive", "Naïve café") != nil,
                              "Fuzzy matching ignores case and diacritics")
        try CoreTests.require(score("ja", "jump-anywhere")! > score("ja", "jumanji")!, "A word start beats a letter inside a word")
        try CoreTests.require(score("jump", "jump-anywhere")! > score("jump", "jxuxmxp-anywhere")!
                                && score("any", "jump-anywhere")! > score("any", "jump-axnxyz")!,
                              "Consecutive letters beat scattered ones")
        try CoreTests.require(score("main", "Main")! > score("main", "Maintenance window")!, "A shorter text wins at equal alignment")
        try CoreTests.require(score("heka main", "Heka · main") != nil && score("main heka", "Heka · main") != nil
                                && score("heka nope", "Heka · main") == nil,
                              "Every word of the query must match, in any order")
        try CoreTests.require(FuzzyMatcher(query: "  ").isEmpty && score("", "Heka") == 0, "An empty query matches everything with no score")
        var reused = FuzzyMatcher(query: "ab")
        let long = reused.score(FuzzyText("xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx a b"))
        try CoreTests.require(long != nil && reused.score(FuzzyText("ab")) == score("ab", "ab") && reused.score(FuzzyText("ba")) == nil,
                              "A reused matcher gives the same scores as a new one")
    }

    private static func index() throws {
        let work = HekaEnvironment(containerNamed: "Work")
        let folder = ProjectFolder(name: "Clients")
        var heka = Project(url: URL(fileURLWithPath: "/tmp/jump/heka"), folderID: folder.id,
                           terminals: [TerminalRecord(name: "Shell"), TerminalRecord(name: "Fix the sidebar")])
        let group = WorktreeGroup(name: "Reviews")
        heka.worktreeGroups = [group]
        heka.worktrees.append(Worktree(name: "feature-jump", path: "/tmp/jump/heka-jump", terminals: [TerminalRecord(name: "Palette agent")], groupID: group.id))
        let remote = Project(url: URL(fileURLWithPath: "/tmp/jump/api"), terminals: [TerminalRecord(name: "Deploy")], environmentID: work.id)
        let shell = heka.worktrees[0].terminals[0].id
        let notes = LayoutPane(content: .file(FilePane(path: "docs/notes.md")))
        heka.worktrees[0].layouts = heka.worktrees[0].layouts(moving: .pane(notes), beside: shell, edge: .trailing)
        let sidebar = heka.worktrees[0].terminals[1].id
        let palette = heka.worktrees[1].terminals[0].id
        let deploy = remote.worktrees[0].terminals[0].id
        var source = JumpSource(workspaces: [EnvironmentSummary(workspace: .main, in: .main, state: .running), EnvironmentSummary(workspace: HekaWorkspace(defaultFor: work), in: work, state: .running)], activeWorkspace: HekaEnvironment.mainID, folders: [folder], projects: [heka, remote],
                                commands: [JumpCommand(target: .command(.newTerminal), title: "New Terminal", symbol: "command", shortcut: "⌘T")],
                                recentTerminals: [sidebar, palette, UUID()], selectedTerminal: sidebar)
        source.summary = {
            if $0 == deploy { return TerminalSummary(agent: .claude, status: .waitingForInput) }
            return $0 == palette ? TerminalSummary(agent: .generic(GenericAgent(id: "gemini", name: "Gemini CLI")), status: .working) : nil
        }
        source.branch = { $0 == "/tmp/jump/heka-jump" ? GitBranch(name: "feat/jump") : nil }
        let index = JumpIndex(source)

        try CoreTests.require(index.results(matching: "").prefix(4).map(\.target) == [.terminal(deploy), .terminal(palette), .terminal(sidebar), .terminal(shell)],
                              "An empty query lists waiting agents, then recent terminals with the current one last, then the others")
        let deployItem = index.items.first { $0.target == .terminal(deploy) }
        try CoreTests.require(deployItem?.subtitle == "Work · api · Main" && deployItem?.agent == .claude && deployItem?.status == .waitingForInput,
                              "A terminal shows its environment, project, worktree and agent status")
        let paletteItem = index.items.first { $0.target == .terminal(palette) }
        try CoreTests.require(paletteItem?.agent?.title == "Gemini CLI" && paletteItem?.status == .working, "A catalog agent shows in Jump Anywhere with its status")
        try CoreTests.require(paletteItem?.subtitle == "heka · feat/jump", "A terminal shows the branch of its worktree when it is known")
        let targets = Set(index.items.map(\.target))
        try CoreTests.require(targets.isSuperset(of: [.environment(work.id), .pane(notes.id), .folder(folder.id), .project(heka.id),
                                                      .project(remote.id), .worktreeGroup(projectID: heka.id, groupID: group.id),
                                                      .worktree(projectID: heka.id, worktreeID: heka.worktrees[1].id), .command(.newTerminal)])
                                && !targets.contains(.worktree(projectID: heka.id, worktreeID: heka.worktrees[0].id))
                                && !targets.contains(.environment(HekaEnvironment.mainID))
                                && index.items.count == 12,
                              "The index lists environments, folders, projects, groups, worktrees, terminals and commands of every environment")
        try CoreTests.require(index.results(matching: "heka").first?.target == .project(heka.id), "A match in the title beats a match in the details")
        try CoreTests.require(index.results(matching: "work deploy").map(\.target) == [.terminal(deploy)]
                                && index.results(matching: "featjump").contains { $0.target == .terminal(palette) },
                              "The environment, project and branch of an item are searchable")
        let paneItem = index.items.first { $0.target == .pane(notes.id) }
        try CoreTests.require(paneItem?.title == "notes.md" && paneItem?.subtitle == "heka · Main" && index.results(matching: "notes").first?.target == .pane(notes.id),
                              "A pane is found by its title and shows its project and worktree")
        try CoreTests.require(index.results(matching: "zzzz").isEmpty, "A query without a match gives no result")

        var other = source
        other.activeWorkspace = work.id
        let fromWork = JumpIndex(other)
        try CoreTests.require(fromWork.items.first { $0.target == .terminal(deploy) }?.subtitle == "api · Main"
                                && fromWork.items.first { $0.target == .terminal(shell) }?.subtitle == "This Mac · heka · Main"
                                && fromWork.items.contains { $0.target == .environment(HekaEnvironment.mainID) },
                              "A result outside the active workspace names its workspace, and the active one is not offered as a destination")
        var single = source
        single.workspaces = [EnvironmentSummary(workspace: .main, in: .main, state: .running)]
        single.projects = [heka]
        let local = JumpIndex(single)
        try CoreTests.require(!local.items.contains { if case .environment = $0.target { true } else { false } }
                                && local.items.first { $0.target == .terminal(shell) }?.subtitle == "heka · Main",
                              "With a single workspace, no destination is offered and none is shown")
        try CoreTests.require(JumpIndex(JumpSource()).isEmpty, "An empty workspace gives an empty index")

        try CoreTests.require(Workspace.recentTerminals([shell, sidebar], using: sidebar) == [sidebar, shell]
                                && Workspace.recentTerminals((0..<40).map { _ in UUID() }, using: shell).count == Workspace.recentTerminalLimit,
                              "Recent terminals move to the front and stay bounded")
        let saved = Workspace(recentTerminals: [shell, sidebar])
        let decoded = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(saved))
        let legacy = try JSONDecoder().decode(Workspace.self, from: Data(#"{"version":1,"recentTerminals":"broken"}"#.utf8))
        try CoreTests.require(decoded.recentTerminals == [shell, sidebar] && legacy.recentTerminals.isEmpty,
                              "Recent terminals persist with the workspace and an unreadable list is ignored")
    }

    private static func benchmark() throws {
        let branches = ["main", "feat/jump-anywhere", "fix/sidebar-reveal", "chore/update-dependencies", "feat/élève-import"]
        let projects = (0..<50).map { projectIndex in
            var project = Project(url: URL(fileURLWithPath: "/tmp/jump-benchmark/project-\(projectIndex)"))
            project.worktrees += (0..<19).map { worktreeIndex in
                Worktree(name: "\(branches[worktreeIndex % branches.count])-\(worktreeIndex)", path: "/tmp/jump-benchmark/\(projectIndex)/\(worktreeIndex)")
            }
            for worktreeIndex in project.worktrees.indices {
                project.worktrees[worktreeIndex].terminals = (0..<4).map { TerminalRecord(name: "Review the pull request \($0) of \(branches[($0 + worktreeIndex) % branches.count])") }
            }
            return project
        }
        let clock = ContinuousClock()
        var index = JumpIndex(JumpSource())
        let build = clock.measure { index = JumpIndex(JumpSource(projects: projects)) }
        try CoreTests.require(index.items.count == 5_000, "The benchmark index holds 5,000 items")

        let keystrokes = ["r", "re", "rev", "revi", "review", "review p", "review pr", "j", "ju", "jump", "jumpany", "project-49 main", "zzzz"]
        var slowest = Duration.zero
        var total = Duration.zero
        for query in keystrokes {
            var count = 0
            let elapsed = clock.measure { count = index.results(matching: query).count }
            try CoreTests.require(count <= JumpIndex.resultLimit, "Results stay bounded")
            slowest = max(slowest, elapsed)
            total += elapsed
        }
        let milliseconds = { (duration: Duration) in Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1e3 }
        print(String(format: "BENCH Jump Anywhere, 5,000 items: index built in %.2f ms; per keystroke %.2f ms average, %.2f ms slowest (%d queries)",
                     milliseconds(build), milliseconds(total) / Double(keystrokes.count), milliseconds(slowest), keystrokes.count))
        fflush(stdout)
        try CoreTests.require(slowest < .milliseconds(250) && build < .seconds(1), "Searching 5,000 items stays under 250 ms per keystroke even unoptimized (about 0.15 ms optimized)")
    }
}

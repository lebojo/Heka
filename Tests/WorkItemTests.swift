import Foundation

enum WorkItemTests {
    static func run() async throws {
        try decoders()
        try branches()
        try errors()
        try await store()
    }

    private static let githubJSON = """
    {"data":{"assigned":{"issueCount":5,"nodes":[
      {"__typename":"Issue","number":7,"title":"Crash on launch","url":"https://github.com/o/r/issues/7","body":"It **crashes**","labels":{"nodes":[{"name":"bug"}]}},
      {"__typename":"PullRequest","number":9,"title":"Fix it","url":"https://github.com/o/r/pull/9","body":null,"isDraft":true,"headRefName":"fix/crash","isCrossRepository":false,"labels":{"nodes":[]}},
      null]},
     "created":{"issueCount":1,"nodes":[{"__typename":"PullRequest","number":9,"title":"Fix it","url":"https://github.com/o/r/pull/9","body":"","isDraft":true,"headRefName":"fix/crash","isCrossRepository":false,"labels":{"nodes":[]}}]},
     "review":{"issueCount":1,"nodes":[{"__typename":"PullRequest","number":11,"title":"Fork","url":"https://github.com/o/r/pull/11","body":"x","isDraft":false,"headRefName":"main","isCrossRepository":true,"labels":{"nodes":[]}}]}}}
    """

    private static func decoders() throws {
        let require = CoreTests.require
        let github = try WorkItemHTTP.decode(GitHubWorkItems.self, from: Data(githubJSON.utf8)).page(repository: "o/r")
        try require(github.items.map(\.identifier) == ["#7", "#9", "#11"] && github.isTruncated, "Decode GitHub items, skip nulls and duplicates, flag truncation")
        try require(github.items[1].kind == .changeRequest && github.items[1].headBranch == "fix/crash" && github.items[1].state == String(localized: "Draft")
                    && github.items[2].headBranch == nil && github.items[0].labels == ["bug"], "Keep the head branch of same-repository pull requests only")
        let gitlab = try ForgeWorkItems.gitlabItems(from: Data("""
        [{"iid":3,"title":"Issue","description":null,"web_url":"https://gitlab.com/g/p/-/issues/3","labels":["a"]},
         {"iid":5,"title":"MR","description":"d","web_url":"https://gitlab.com/g/p/-/merge_requests/5","labels":[],"source_branch":"feat","draft":false,"source_project_id":1,"target_project_id":1}]
        """.utf8))
        let gitlabPage = ForgeWorkItems.gitlabPage([gitlab, gitlab], repository: "g/p")
        try require(gitlabPage.items.map(\.identifier) == ["#3", "!5"] && gitlabPage.items[1].headBranch == "feat", "Decode GitLab issues and merge requests, deduplicated")
        try require(throwsUnreadable { try ForgeWorkItems.gitlabItems(from: Data("{}".utf8)) }, "Report an unreadable GitLab answer")
        try require(WorkItem(source: .github, identifier: "A", title: "t", state: "", url: URL(string: "https://a.test")!, details: String(repeating: "x", count: 30_000)).details.count == WorkItem.descriptionLimit,
                    "Cap descriptions")
        print("PASS work item decoders")
    }

    private static func throwsUnreadable(_ body: () throws -> Any) -> Bool {
        do { _ = try body(); return false } catch WorkItemError.unreadable { return true } catch { return false }
    }

    private static func branches() throws {
        let require = CoreTests.require
        func item(_ identifier: String, _ title: String, suggested: String? = nil, head: String? = nil) -> WorkItem {
            WorkItem(source: .github, identifier: identifier, title: title, state: "", url: URL(string: "https://a.test/\(identifier)")!, details: nil,
                     suggestedBranch: suggested, headBranch: head)
        }
        try require(WorkItemBranch.derived(for: item("ENG-1", "Add Café search!")) == "eng-1-add-cafe-search", "Slug the identifier and title")
        try require(WorkItemBranch.derived(for: item("#7", "Crash/Launch")) == "7-crash-launch", "Never keep separators or hashes")
        try require(WorkItemBranch.derived(for: item("ENG-1", "x", suggested: "ana/eng-1-x")) == "ana/eng-1-x", "Prefer the tracker's branch name")
        try require(WorkItemBranch.derived(for: item("ENG-1", "x", suggested: "bad..name")) == "eng-1-x", "Ignore an invalid suggested branch")
        try require(WorkItemBranch.derived(for: item("", "日本語")) == "task", "Fall back when nothing is usable")
        try require(WorkItemBranch.proposal(forPrompt: "Fix the Café bug!", existing: ["fix-the-cafe-bug"]) == "fix-the-cafe-bug-2", "Make a prompt branch unique")
        try require(WorkItemBranch.proposal(forPrompt: "日本語", existing: []) == "task", "Fall back for a prompt without a slug")
        try require(WorkItemBranch.slug(String(repeating: "a", count: 200)).count <= WorkItemBranch.slugLimit, "Bound the slug")
        for name in ["", "-x", "a b", "a..b", "a/", "/a", "a.lock", "a@{b", "a~b", "@", "a//b", "a/.b"] {
            try require(!WorkItemBranch.isValid(name), "Reject the ref name \(name)")
        }
        try require(WorkItemBranch.isValid("feature/eng-1") && WorkItemBranch.isValid("fix_1.2"), "Accept usual ref names")
        try require(WorkItemBranch.unique("a", existing: ["a", "a-2"]) == "a-3" && WorkItemBranch.unique("b", existing: ["a"]) == "b", "Make branch names unique")
        try require(WorkItemBranch.proposal(for: item("1", "t", head: "fix/x"), existing: ["fix/x"]) == "fix/x", "Reuse the branch of a pull request")
        let worktree = Worktree(name: "eng-1-x", path: "/w", terminals: [])
        let main = Worktree(name: "eng-1-x", path: "/m", isPrimary: true, terminals: [])
        var project = Project(url: URL(fileURLWithPath: "/m"))
        project.worktrees = [main, worktree]
        let found = WorkItemBranch.existingWorktree(for: item("ENG-1", "x"), in: [project])
        try require(found?.worktreeID == worktree.id && WorkItemBranch.existingWorktree(for: item("ENG-2", "y"), in: [project]) == nil,
                    "Find the worktree of a task by branch, ignoring the main folder")
        var other = Project(url: URL(fileURLWithPath: "/o"))
        let renamed = Worktree(name: "my-own-branch", path: "/o/w", terminals: [])
        other.worktrees.append(renamed)
        var settings = TaskSettings()
        settings.remember(itemID: "a", projectID: other.id, branch: "my-own-branch")
        try require(WorkItemBranch.existingWorktree(for: item("ENG-1", "x"), remembered: settings.startedWork(for: "a"), in: [project, other])?.worktreeID == renamed.id,
                    "The branch chosen when the work started is found again, in its own project")
        try require(WorkItemBranch.existingWorktree(for: item("ENG-1", "x"), remembered: settings.startedWork(for: "a"), in: [project])?.worktreeID == worktree.id
                    && WorkItemBranch.existingWorktree(for: item("ENG-9", "z"), remembered: TaskSettings.StartedWork(itemID: "z", projectID: project.id, branch: "eng-1-x"), in: [other]) == nil,
                    "A remembered branch of another project is not matched by name alone")
        for index in 0..<(TaskSettings.startedWorkLimit + 5) { settings.remember(itemID: "i\(index)", projectID: other.id, branch: "b") }
        try require(settings.startedWork.count == TaskSettings.startedWorkLimit && settings.startedWork(for: "a") == nil, "The remembered branches are bounded")
        let decoded = try JSONDecoder().decode(TaskSettings.self, from: JSONEncoder().encode(settings))
        let legacy = try JSONDecoder().decode(TaskSettings.self, from: Data("{}".utf8))
        try require(decoded.startedWork == settings.startedWork && legacy.startedWork.isEmpty, "Settings without remembered branches still load")
        let prompt = WorkItemPrompt.make(template: " Do it. ", item: WorkItem(source: .github, identifier: "#1", title: "T", state: "", url: URL(string: "https://a.test/1")!, details: "Body"))
        try require(prompt.hasPrefix("Do it.\n\nTask: #1\nURL: https://a.test/1\n\n") && prompt.hasSuffix("```\nT\n\nBody\n```"), "Build the prompt from the template and the task")
        print("PASS work item branches")
    }

    private static func errors() throws {
        let require = CoreTests.require
        try require(WorkItemError.forge("To get started with GitHub CLI, please run:  gh auth login", source: .github) == .signedOut(.github), "gh signed out")
        try require(WorkItemError.forge("GraphQL: Could not resolve to a Repository with the name 'a/b'.", source: .github) == .notFound(.github), "gh missing repository")
        try require(WorkItemError.forge("API rate limit exceeded for user", source: .github) == .rateLimited(retryAfter: nil), "gh rate limit")
        try require(WorkItemError.forge("dial tcp: lookup gitlab.com: no such host", source: .gitlab) == .offline, "glab offline")
        try require(WorkItemError.forge("something else", source: .gitlab) == nil, "Unknown CLI failure stays as is")
        let longFence = WorkItemPrompt.make(template: "Do it.", item: WorkItem(source: .github, identifier: "A-1", title: "T", state: "Open", url: URL(string: "https://a.test/A-1")!, details: "x ```` y"))
        try require(longFence.contains("`````\nT\n\nx ```` y\n`````"), "Fence the task description")
        print("PASS work item error mapping")
    }

    private static func store() async throws {
        let require = CoreTests.require
        let first = Project(url: URL(fileURLWithPath: "/a"))
        let second = Project(url: URL(fileURLWithPath: "/b"))
        let item = WorkItem(source: .github, identifier: "#1", title: "t", state: "", url: URL(string: "https://a.test/1")!, details: nil)
        let calls = LoadCounter()
        let store = await WorkItemStore { path in
            await calls.increment()
            return path == "/a" ? .loaded(WorkItemPage(items: [item])) : .failed(.noRemote)
        }
        await store.refresh(first.id, at: first.path)
        await store.refresh(second.id, at: second.path)
        let (outcomes, loading) = await MainActor.run { (store.outcomes, store.loading) }
        try require(outcomes == [first.id: .loaded(WorkItemPage(items: [item])), second.id: .failed(.noRemote)] && loading.isEmpty,
                    "Each project keeps its own outcome")
        await store.refresh(first.id, at: first.path)
        let reused = await calls.count
        try require(reused == 2, "Reuse a recent result")
        await store.invalidate(first.id)
        await store.refresh(first.id, at: first.path)
        let refreshed = await calls.count
        try require(refreshed == 3, "Refresh on request")
        print("PASS work item store")
    }
}

private actor LoadCounter {
    private(set) var count = 0

    func increment() { count += 1 }
}

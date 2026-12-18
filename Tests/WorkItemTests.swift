import Foundation

enum WorkItemTests {
    static func run() async throws {
        try decoders()
        try branches()
        try errors()
        try await clients()
        try await store()
        try benchmark()
    }

    private static let githubJSON = """
    {"data":{"assigned":{"issueCount":5,"nodes":[
      {"__typename":"Issue","number":7,"title":"Crash on launch","url":"https://github.com/o/r/issues/7","body":"It **crashes**","labels":{"nodes":[{"name":"bug"}]}},
      {"__typename":"PullRequest","number":9,"title":"Fix it","url":"https://github.com/o/r/pull/9","body":null,"isDraft":true,"headRefName":"fix/crash","isCrossRepository":false,"labels":{"nodes":[]}},
      null]},
     "created":{"issueCount":1,"nodes":[{"__typename":"PullRequest","number":9,"title":"Fix it","url":"https://github.com/o/r/pull/9","body":"","isDraft":true,"headRefName":"fix/crash","isCrossRepository":false,"labels":{"nodes":[]}}]},
     "review":{"issueCount":1,"nodes":[{"__typename":"PullRequest","number":11,"title":"Fork","url":"https://github.com/o/r/pull/11","body":"x","isDraft":false,"headRefName":"main","isCrossRepository":true,"labels":{"nodes":[]}}]}}}
    """

    private static let linearJSON = """
    {"data":{"viewer":{"name":"Ana","assignedIssues":{"nodes":[
      {"identifier":"ENG-12","title":"Add search","description":"Details","url":"https://linear.app/t/issue/ENG-12","branchName":"ana/eng-12-add-search","priority":2,"priorityLabel":"High","state":{"name":"In Progress"},"team":{"key":"ENG","name":"Engineering"},"labels":{"nodes":[{"name":"ui"}]}},
      {"identifier":"ENG-13","title":"Bad url","description":null,"url":"javascript:alert(1)","branchName":null,"priority":0,"priorityLabel":"No priority","state":null,"team":null,"labels":null}],
      "pageInfo":{"hasNextPage":false,"endCursor":null}}}}}
    """

    private static let jiraJSON = """
    {"issues":[{"key":"APP-4","fields":{"summary":"Login","status":{"name":"To Do"},"priority":{"name":"Medium"},"labels":["web"],"project":{"key":"APP","name":"App"},
      "description":{"type":"doc","version":1,"content":[
        {"type":"heading","attrs":{"level":2},"content":[{"type":"text","text":"Goal"}]},
        {"type":"paragraph","content":[{"type":"text","text":"Fix "},{"type":"text","text":"login","marks":[{"type":"strong"}]},{"type":"text","text":" now","marks":[{"type":"link","attrs":{"href":"https://x.test"}}]}]},
        {"type":"bulletList","content":[{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"text","text":"one"}]}]},{"type":"listItem","content":[{"type":"paragraph","content":[{"type":"text","text":"two"}]}]}]},
        {"type":"codeBlock","attrs":{"language":"swift"},"content":[{"type":"text","text":"let a = 1"}]}]}}}],"nextPageToken":null,"isLast":true}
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
        let linear = try JSONDecoder().decode(LinearIssues.self, from: Data(linearJSON.utf8))
        let linearItems = linear.data?.viewer.assignedIssues?.nodes.compactMap(\.workItem) ?? []
        try require(linearItems.count == 1 && linearItems[0].suggestedBranch == "ana/eng-12-add-search" && linearItems[0].container == "ENG"
                    && linearItems[0].labels == ["High", "ui"], "Decode Linear issues and drop unsafe URLs")
        let jira = try JSONDecoder().decode(JiraIssues.self, from: Data(jiraJSON.utf8))
        let item = jira.issues[0].workItem(site: URL(string: "https://t.atlassian.net")!)
        try require(item.url.absoluteString == "https://t.atlassian.net/browse/APP-4" && item.container == "APP", "Build the Jira browse URL")
        try require(item.details == "## Goal\n\nFix **login**[ now](https://x.test)\n\n- one\n- two\n\n```swift\nlet a = 1\n```", "Convert Jira rich text to Markdown: \(item.details)")
        try require(WorkItem(source: .jira, identifier: "A", title: "t", state: "", url: URL(string: "https://a.test")!, details: String(repeating: "x", count: 30_000)).details.count == WorkItem.descriptionLimit,
                    "Cap descriptions")
        print("PASS work item decoders")
    }

    private static func throwsUnreadable(_ body: () throws -> Any) -> Bool {
        do { _ = try body(); return false } catch WorkItemError.unreadable { return true } catch { return false }
    }

    private static func branches() throws {
        let require = CoreTests.require
        func item(_ identifier: String, _ title: String, suggested: String? = nil, head: String? = nil) -> WorkItem {
            WorkItem(source: .linear, identifier: identifier, title: title, state: "", url: URL(string: "https://a.test/\(identifier)")!, details: nil,
                     suggestedBranch: suggested, headBranch: head)
        }
        try require(WorkItemBranch.derived(for: item("ENG-1", "Add Café search!")) == "eng-1-add-cafe-search", "Slug the identifier and title")
        try require(WorkItemBranch.derived(for: item("#7", "Crash/Launch")) == "7-crash-launch", "Never keep separators or hashes")
        try require(WorkItemBranch.derived(for: item("ENG-1", "x", suggested: "ana/eng-1-x")) == "ana/eng-1-x", "Prefer the tracker's branch name")
        try require(WorkItemBranch.derived(for: item("ENG-1", "x", suggested: "bad..name")) == "eng-1-x", "Ignore an invalid suggested branch")
        try require(WorkItemBranch.derived(for: item("", "日本語")) == "task", "Fall back when nothing is usable")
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
        let now = Date(timeIntervalSince1970: 1_000)
        try require(WorkItemError.http(status: 200, headers: [:], source: .jira) == nil, "Accept 2xx")
        try require(WorkItemError.http(status: 401, headers: [:], source: .jira) == .invalidCredentials(.jira), "Map 401 to invalid credentials")
        try require(WorkItemError.http(status: 400, headers: [:], source: .linear, code: "AUTHENTICATION_ERROR") == .invalidCredentials(.linear), "Map Linear authentication errors")
        try require(WorkItemError.http(status: 429, headers: ["Retry-After": "30"], source: .jira, now: now) == .rateLimited(retryAfter: 30), "Read Retry-After")
        try require(WorkItemError.http(status: 400, headers: ["X-RateLimit-Requests-Reset": "1005000"], source: .linear, code: "RATELIMITED", now: now) == .rateLimited(retryAfter: 5),
                    "Read Linear's reset in milliseconds")
        try require(WorkItemError.http(status: 429, headers: [:], source: .jira) == .rateLimited(retryAfter: nil), "Rate limit without delay")
        try require(WorkItemError.http(status: 503, headers: [:], source: .jira) == .server(status: 503) && WorkItemError.server(status: 503).message.contains("503"), "Show the server status")
        try require(WorkItemError.network(URLError(.notConnectedToInternet)) == .offline && WorkItemError.network(URLError(.timedOut)) == .timedOut, "Map network failures")
        try require(WorkItemError.notConfigured(.linear).needsSettings && !WorkItemError.offline.needsSettings, "Offer Settings only for credentials")
        try require(WorkItemError.http(status: 404, headers: [:], source: .jira) == .notFound(.jira), "Map 404 to not found")
        try require(WorkItemError.forge("To get started with GitHub CLI, please run:  gh auth login", source: .github) == .signedOut(.github), "gh signed out")
        try require(WorkItemError.forge("GraphQL: Could not resolve to a Repository with the name 'a/b'.", source: .github) == .notFound(.github), "gh missing repository")
        try require(WorkItemError.forge("API rate limit exceeded for user", source: .github) == .rateLimited(retryAfter: nil), "gh rate limit")
        try require(WorkItemError.forge("dial tcp: lookup gitlab.com: no such host", source: .gitlab) == .offline, "glab offline")
        try require(WorkItemError.forge("something else", source: .gitlab) == nil, "Unknown CLI failure stays as is")
        let longFence = WorkItemPrompt.make(template: "Do it.", item: WorkItem(source: .jira, identifier: "A-1", title: "T", state: "Open", url: URL(string: "https://a.test/A-1")!, details: "x ```` y"))
        try require(longFence.contains("`````\nT\n\nx ```` y\n`````"), "Fence the task description")
        let jira = try? JiraClient.checked(Data(#"{"errorMessages":["The JQL is wrong."]}"#.utf8), response(400))
        try require(jira == nil, "Reject a Jira 400")
        print("PASS work item error mapping")
    }

    private static func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "https://a.test")!, statusCode: status, httpVersion: nil, headerFields: headers)!
    }

    private static func clients() async throws {
        let require = CoreTests.require
        let linear = try await LinearClient.issues(apiKey: "k") { request in
            try require(request.value(forHTTPHeaderField: "Authorization") == "k", "Send the Linear key as is")
            return (Data(linearJSON.utf8), response(200))
        }
        try require(linear.items.count == 1 && !linear.isTruncated, "Load Linear issues")
        do {
            _ = try await LinearClient.issues(apiKey: "k") { _ in (Data(), response(401)) }
            throw WorkspaceError(message: "FAIL: expected an error")
        } catch WorkItemError.invalidCredentials(.linear) {}
        let account = JiraAccount(site: "t.atlassian.net", email: "a@b.c", token: "tok")
        try require(account?.site.absoluteString == "https://t.atlassian.net" && account?.authorization == "Basic " + Data("a@b.c:tok".utf8).base64EncodedString()
                    && JiraAccount(site: "http://t.atlassian.net", email: "a", token: "t") == nil && JiraAccount(site: "t.atlassian.net", email: "", token: "t") == nil,
                    "Validate the Jira account")
        nonisolated(unsafe) var calls = 0
        let jira = try await JiraClient.issues(account: account!) { request in
            calls += 1
            let page = calls == 1 ? jiraJSON.replacingOccurrences(of: "\"nextPageToken\":null,\"isLast\":true", with: "\"nextPageToken\":\"n\",\"isLast\":false") : jiraJSON
            return (Data(page.utf8), response(200))
        }
        try require(calls == 2 && jira.items.count == 2, "Follow the Jira page token")
        print("PASS work item clients")
    }

    private static func store() async throws {
        let require = CoreTests.require
        let first = Project(url: URL(fileURLWithPath: "/a"))
        let second = Project(url: URL(fileURLWithPath: "/b"))
        let item = WorkItem(source: .github, identifier: "#1", title: "t", state: "", url: URL(string: "https://a.test/1")!, details: nil)
        let store = await WorkItemStore { (kind, _) -> WorkItemSection.Outcome? in
            switch kind {
            case .project(let id): id == first.id ? .loaded(WorkItemPage(items: [item])) : .failed(.noRemote)
            case .linear: .failed(.notConfigured(.linear))
            case .jira: nil
            }
        }
        let inputs = WorkItemStore.Inputs(projects: [first, second], settings: TaskSettings())
        await store.refresh(inputs)
        let (sections, refreshing) = await MainActor.run { (store.sections, store.isRefreshing) }
        try require(sections.count == 4 && !refreshing, "One section per project, Linear and Jira")
        try require(sections[0].outcome == .loaded(WorkItemPage(items: [item])) && sections[1].outcome == .failed(.noRemote)
                    && sections[2].outcome == .failed(.notConfigured(.linear)) && sections[3].outcome == nil,
                    "A failing source never hides the others")
        print("PASS work item store")
    }

    private static func benchmark() throws {
        let issues = (0..<1_000).map { index in
            "{\"identifier\":\"ENG-\(index)\",\"title\":\"Issue \(index)\",\"description\":\"\(String(repeating: "text ", count: 200))\",\"url\":\"https://linear.app/t/issue/ENG-\(index)\",\"branchName\":\"b-\(index)\",\"priority\":1,\"priorityLabel\":\"Urgent\",\"state\":{\"name\":\"Todo\"},\"team\":{\"key\":\"ENG\",\"name\":\"E\"},\"labels\":{\"nodes\":[{\"name\":\"a\"}]}}"
        }
        let data = Data("{\"data\":{\"viewer\":{\"name\":\"A\",\"assignedIssues\":{\"nodes\":[\(issues.joined(separator: ","))],\"pageInfo\":{\"hasNextPage\":false,\"endCursor\":null}}}}}".utf8)
        let clock = ContinuousClock()
        var count = 0
        let elapsed = try clock.measure { count = try JSONDecoder().decode(LinearIssues.self, from: data).data?.viewer.assignedIssues?.nodes.compactMap(\.workItem).count ?? 0 }
        try CoreTests.require(count == 1_000 && elapsed < .milliseconds(500), "Decode a large Linear payload quickly (\(elapsed))")
        print("PASS work item benchmark: 1000 issues, \(data.count / 1024) KiB decoded in \(elapsed)")
    }
}

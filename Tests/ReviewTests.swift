import Foundation

enum ReviewTests {
    static func run(root: URL) async throws {
        try dates()
        try threads()
        try anchors()
        try gitlabPositions()
        try renamedPaths()
        try diffFocus()
        try reviewBases()
        try prompts()
        try agentRequests()
        try await sessions()
        try await replies(root: root)
    }

    private static func dates() throws {
        let require = CoreTests.require
        try require(ForgeDate.parse("2026-11-30T10:00:00Z") != nil && ForgeDate.parse("2026-11-30T10:00:00.250Z") != nil
                    && ForgeDate.parse("0001-01-01T00:00:00Z") == nil && ForgeDate.parse("") == nil && ForgeDate.parse(nil) == nil,
                    "Parse forge dates with or without fractions and ignore zero dates")
        try require(ForgeDate.duration(from: "2026-11-30T10:00:00Z", to: "2026-11-30T11:02:03Z") == .seconds(3_723)
                    && ForgeDate.duration(from: "2026-11-30T10:00:00Z", to: "2026-11-30T09:00:00Z") == nil
                    && ForgeDate.duration(from: "2026-11-30T10:00:00Z", to: nil) == nil, "Measure check durations only when both ends are known")
        let check = try JSONDecoder().decode(RemoteCheck.self, from: Data("""
        {"name":"Build","status":"COMPLETED","conclusion":"SUCCESS","startedAt":"2026-11-30T10:00:00Z","completedAt":"2026-11-30T10:00:42Z"}
        """.utf8))
        let running = PipelineRun(databaseId: 1, displayTitle: "CI", workflowName: "Build", status: "in_progress", conclusion: "", headSha: "a", url: "u",
                                  startedAt: "2026-11-30T10:00:00Z", updatedAt: "2026-11-30T10:00:10Z")
        try require(check.duration == .seconds(42) && running.duration == nil, "Show the duration of finished checks and runs only")
        print("PASS forge dates and check durations")
    }

    private static func threads() throws {
        let require = CoreTests.require
        let comment = ReviewComment(id: "1", author: "ana", body: "\n  First **line**  \nsecond", createdAt: nil, url: nil)
        let open = ReviewThread(id: "a", path: "a.swift", line: 3, comments: [comment])
        let resolved = ReviewThread(id: "b", path: "b.swift", line: nil, isResolved: true, comments: [comment])
        let empty = ReviewThread(id: "c", path: nil, line: nil, comments: [])
        let general = ReviewThread(id: "d", path: nil, line: nil, comments: [comment])
        try require(ReviewThread.ordered([resolved, open, empty, general]).map(\.id) == ["a", "d", "b"],
                    "Order threads unresolved first and drop empty ones")
        try require(comment.excerpt == "First **line**" && String(comment.formattedBody.characters).contains("First line"),
                    "Summarize a comment by its first line and render its Markdown")
        try require(open.location == "a.swift:3" && resolved.location == "b.swift" && general.location == nil
                    && open.change?.path == "a.swift" && general.change == nil, "Locate threads on their file and line")
        let snapshot = RemoteSnapshot(repository: RemoteRepository(nameWithOwner: "o/r", url: "u", description: nil), changeRequest: nil, runs: [],
                                      changeRequestError: nil, checksError: nil, reviewThreads: [open], reviewsError: nil)
        let decoded = try JSONDecoder().decode(RemoteSnapshot.self, from: try JSONEncoder().encode(snapshot))
        let legacy = try JSONDecoder().decode(RemoteSnapshot.self, from: Data("""
        {"hosting":"github","repository":{"nameWithOwner":"o/r","url":"u"},"runs":[]}
        """.utf8))
        try require(decoded == snapshot && legacy.reviewThreads == nil && legacy.reviewsError == nil,
                    "Review threads travel in the remote snapshot and stay optional for older peers")
        print("PASS review threads")
    }

    private static func anchors() throws {
        let require = CoreTests.require
        let thread = ReviewThread(id: "a", path: "a.swift", line: 120, comments: [])
        let checkedOut = thread.anchored(at: "abc", localHead: "abc")
        let ahead = thread.anchored(at: "abc", localHead: "def")
        var outdated = ahead
        outdated.isOutdated = true
        let general = ReviewThread(id: "b", path: nil, line: nil, comments: []).anchored(at: "abc", localHead: "def")
        try require(checkedOut.focusLine == 120 && !checkedOut.isOnOtherCommit, "Focus the line when the local HEAD is the reviewed commit")
        try require(ahead.focusLine == nil && ahead.isOnOtherCommit && thread.focusLine == nil
                    && thread.anchored(at: "", localHead: "").focusLine == nil && thread.anchored(at: "abc", localHead: nil).isOnOtherCommit,
                    "Never focus a line numbered on another commit or on an unknown one")
        try require(outdated.focusLine == nil && !outdated.isOnOtherCommit && !general.isOnOtherCommit,
                    "Outdated and general comments have no line to warn about")
        let decoded = try JSONDecoder().decode(ReviewThread.self, from: try JSONEncoder().encode(ahead))
        let legacy = try JSONDecoder().decode(ReviewThread.self, from: Data(#"{"id":"a","path":"a.swift","line":3,"side":"new","isResolved":false,"isOutdated":false,"comments":[]}"#.utf8))
        try require(decoded == ahead && legacy.anchor == nil, "The anchor travels with the thread and stays optional for older peers")
        try require(checkedOut.reanchored(localHead: "def").focusLine == nil && ahead.reanchored(localHead: "abc").focusLine == 120
                    && thread.reanchored(localHead: "abc").anchor == nil,
                    "A snapshot kept across a local commit follows the new HEAD")
        print("PASS review anchors on the local HEAD")
    }

    private static func gitlabPositions() throws {
        let require = CoreTests.require
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let discussions = try decoder.decode([GitLabDiscussion].self, from: Data("""
        [{"id":"current","notes":[{"id":1,"body":"a","position":{"new_path":"a.rb","old_path":"a.rb","new_line":3,"old_line":null,"head_sha":"abc"}}]},
         {"id":"old","notes":[{"id":2,"body":"b","position":{"new_path":"a.rb","old_path":"a.rb","new_line":3,"old_line":null,"head_sha":"older"}}]},
         {"id":"unknown","notes":[{"id":3,"body":"c","position":{"new_path":"a.rb","old_path":"a.rb","new_line":3,"old_line":null}}]}]
        """.utf8))
        let threads = discussions.compactMap { $0.reviewThread(of: changeRequest(base: "main")) }
        try require(threads.map(\.isOutdated) == [false, true, false], "A GitLab position on an older head than the merge request is outdated")
        print("PASS GitLab discussion positions against the merge request head")
    }

    private static func renamedPaths() throws {
        let require = CoreTests.require
        let compared = GitChange.parseNameStatus(Data("R090\0old.swift\0new.swift\0A\0added.swift\0R100\0added.swift.orig\0moved.swift\0".utf8))
        try require(GitChange.matching("new.swift", in: compared)?.originalPath == "old.swift"
                    && GitChange.matching("old.swift", in: compared)?.path == "new.swift"
                    && GitChange.matching("added.swift", in: compared)?.indexStatus == "A"
                    && GitChange.matching("missing.swift", in: compared) == nil,
                    "Resolve a thread's path to its renamed change, by its new or its old path")
        try require(compared[1].mayHideRename && !compared[0].mayHideRename
                    && !GitChange(path: "m", originalPath: nil, indexStatus: "M", worktreeStatus: " ").mayHideRename,
                    "Only added or deleted paths can hide a rename outside the pathspec")
        print("PASS renamed paths of review threads")
    }

    private static func diffFocus() throws {
        let require = CoreTests.require
        let diff = GitDiff(path: "f", sections: [GitDiffSection(kind: .committed, patch: "@@ -1,4 +1,4 @@\n a\n-b\n+c\n d\n-e\n")])
        guard let section = diff.onlySection, let added = diff.focus(on: 2, side: .new), let removed = diff.focus(on: 2, side: .old),
              let context = diff.focus(on: 3, side: .new) else { throw WorkspaceError(message: "FAIL: review focus missing") }
        let text = { (focus: DiffFocus) in section.lines.first { $0.id == focus.line }?.text }
        try require(text(added) == "c" && text(removed) == "b" && text(context) == "d" && added.row == removed.row && added.section == .committed
                    && added.target(in: .unified) == added.line && added.target(in: .split) == added.row,
                    "Focus the commented line on its side, in the unified and the split layout")
        let roundTrips = section.rows.allSatisfy { row in
            diff.firstRow(of: [row[in: section.kind]], from: .split, to: .unified)
                .flatMap { diff.firstRow(of: [$0], from: .unified, to: .split) } == row[in: section.kind]
        }
        try require(roundTrips && diff.firstRow(of: [], from: .split, to: .unified) == nil, "Switching the diff layout keeps the first visible row, hunk headers included")
        try require(diff.focus(on: 4, side: .old).map(text) == "e" && diff.focus(on: 9, side: .new) == nil,
                    "Focus removed lines and ignore lines outside the diff")
        print("PASS diff focus on review comments")
    }

    private static func reviewBases() throws {
        let require = CoreTests.require
        var snapshot = LocalGitSnapshot(root: "/r", branch: GitBranch(name: "feature"), headSHA: "abc", changes: [])
        snapshot.primaryRemote = "origin"
        snapshot.pushRemote = "fork"
        let request = changeRequest(base: "main")
        try require(snapshot.reviewBases(for: request).map(\.reference) == ["refs/remotes/origin/main", "refs/remotes/fork/main", "refs/heads/main"],
                    "Compare review comments with the base branch of each remote, then the local one")
        snapshot.pushRemote = "origin"
        try require(snapshot.reviewBases(for: request).map(\.reference) == ["refs/remotes/origin/main", "refs/heads/main"]
                    && snapshot.reviewBases(for: changeRequest(base: "bad base")).isEmpty, "Skip duplicate remotes and invalid branch names")
        print("PASS review comparison bases")
    }

    private static func prompts() throws {
        let require = CoreTests.require
        let first = ReviewThread(id: "a", path: "a.swift", line: 3, comments: [
            ReviewComment(id: "1", author: "ana", body: "Rename this\nplease", createdAt: nil, url: "https://example.com/1"),
            ReviewComment(id: "2", author: "bob", body: "Agreed", createdAt: nil, url: nil)])
        let second = ReviewThread(id: "b", path: "b.swift", line: 7, side: .old, isOutdated: true, comments: [
            ReviewComment(id: "3", author: "cy", body: "Why?", createdAt: nil, url: nil)])
        let general = ReviewThread(id: "c", path: nil, line: nil, comments: [ReviewComment(id: "4", author: "cy", body: "LGTM", createdAt: nil, url: nil)])
        let fix = ReviewPrompt.fix([first, second, general], template: "  Fix these.\n")
        try require(fix.hasPrefix("Fix these.\n\n## 1. `a.swift:3`\n\n**@ana** (https://example.com/1):\n> Rename this\n> please\n\n**@bob**:\n> Agreed")
                    && fix.contains("## 2. `b.swift:7` (removed line) (outdated)") && fix.contains("## 3. General comment\n\n**@cy**:\n> LGTM"),
                    "The fix prompt lists every selected comment with its file and line")
        try require(AgentPrompts.defaultReviewFix.contains("multiple agents in parallel"), "The default fix prompt suggests parallel agents")
        let reply = ReviewPrompt.reply(to: first, diff: String(repeating: "x", count: ReviewPrompt.diffLimit + 10))
        try require(reply.contains("Do not modify any file") && reply.contains("## Thread on `a.swift:3`") && reply.contains("> Agreed")
                    && reply.contains("```diff\n") && reply.hasSuffix("\n[…]\n```"), "The reply prompt grounds the draft in the thread and a bounded diff")
        try require(!ReviewPrompt.reply(to: general, diff: nil).contains("```diff"), "A general comment's reply prompt has no diff")
        let windows = ReviewThread(id: "e", path: "e.swift", line: 2, isResolved: true, comments: [
            ReviewComment(id: "5", author: "di", body: "One\r\nTwo\r\n\r\nThree", createdAt: nil, url: nil)])
        try require(ReviewPrompt.fix([windows], template: "Fix").contains("## 1. `e.swift:2` (resolved)\n\n**@di**:\n> One\n> Two\n> \n> Three")
                    && !ReviewPrompt.fix([first], template: "Fix").contains("(resolved)"),
                    "Quote every line of CRLF comments and mark resolved threads")
        try require(ReviewPrompt.reply(to: first.anchored(at: "abc", localHead: "def"), diff: nil).contains("`a.swift:3` (line numbered on the remote head")
                    && !ReviewPrompt.reply(to: first.anchored(at: "abc", localHead: "abc"), diff: nil).contains("remote head"),
                    "Tell the agent when the line is numbered on another commit than the local HEAD")
        print("PASS review prompts")
    }

    private static func agentRequests() throws {
        let require = CoreTests.require
        var launch = AgentLaunch()
        launch.skipsPermissions = true
        var chosen = launch
        chosen.agent = .codex
        let request = AgentRequest.reviewFix(prompt: "Fix it", launch: chosen)
        try require(request.prompt(from: AgentPrompts()) == "Fix it" && request.launch(from: launch).agent == .codex
                    && request.launch(from: launch).skipsPermissions && AgentRequest.commit.launch(from: launch) == launch,
                    "Sending review comments runs the chosen agent with the default launch options")
        let prompts = try JSONDecoder().decode(AgentPrompts.self, from: Data(#"{"commit":"c"}"#.utf8))
        var edited = AgentPrompts()
        edited.reviewFix = "Mine"
        let roundTrip = try JSONDecoder().decode(AgentPrompts.self, from: try JSONEncoder().encode(edited))
        try require(prompts.commit == "c" && prompts.reviewFix == AgentPrompts.defaultReviewFix && roundTrip.reviewFix == "Mine",
                    "Saved prompts keep an edited review fix prompt and default the missing one")
        try require(ConversationAgent.allCases.allSatisfy { $0.draftCommand("P").first == $0.rawValue && $0.draftCommand("P").contains("P") }
                    && ConversationAgent.claude.draftCommand("P") == ["claude", "-p", "--disallowedTools", "Bash,Edit,Write,NotebookEdit,WebFetch", "--no-session-persistence", "P"],
                    "Draft replies with a one-shot command of each agent")
        print("PASS review fix requests")
    }

    @MainActor private static func sessions() async throws {
        let require = CoreTests.require
        let open = ReviewThread(id: "a", path: "a.swift", line: 1, comments: [])
        let resolved = ReviewThread(id: "b", path: "b.swift", line: 2, isResolved: true, comments: [])
        let review = ReviewSession()
        review.toggleSelection(of: [open, resolved])
        try require(review.selection == ["a"] && review.selectsAll(of: [open, resolved]), "Select All picks the unresolved threads only")
        review.toggleSelection(of: [open, resolved])
        try require(review.selection.isEmpty && !review.selectsAll(of: [resolved]), "Deselect All clears the selection")
        let queues = GitActionQueues()
        try require(queues.queue(at: "/r").review(on: "feature") === queues.queue(at: "/r").review(on: "feature")
                    && queues.queue(at: "/r").review(on: "feature") !== queues.queue(at: "/r").review(on: "main")
                    && queues.queue(at: "/r").review(on: "feature") !== queues.queue(at: "/s").review(on: "feature"),
                    "Keep review state per worktree and branch")

        var posts: [String] = []
        let (gate, opener) = AsyncStream.makeStream(of: Void.self)
        review[draft: "a"] = "  Thanks  "
        review.postReply(to: "a") { body in
            posts.append(body)
            for await _ in gate { break }
        }
        review.postReply(to: "a") { posts.append($0) }
        try require(review.phases["a"] == .posting && !review.canPost(to: "a"), "Refuse a second post while one is in flight")
        opener.yield()
        try await waitUntil({ review.phases["a"] == nil }, "Finish the post")
        try require(posts == ["Thanks"] && review.drafts["a"] == nil && review.errors["a"] == nil, "Post a reply once and clear its draft")
        review.postReply(to: "a") { posts.append($0) }
        try require(review.phases["a"] == nil && posts == ["Thanks"], "Never post an empty reply")

        review[draft: "a"] = "Again"
        review.postReply(to: "a") { _ in throw WorkspaceError(message: "Offline") }
        try await waitUntil({ review.phases["a"] == nil }, "Finish the failed post")
        try require(review.drafts["a"] == "Again" && review.errors["a"] != nil, "Keep the reply and show the error when posting fails")

        let (hold, holder) = AsyncStream.makeStream(of: Void.self)
        review.draftReply(to: "b") {
            for await _ in hold {}
            return "Late"
        }
        try require(review.phases["b"] == .drafting, "Draft a reply")
        review.stopDrafting("b")
        try require(review.phases["b"] == nil, "Stop a draft at once")
        review.draftReply(to: "b") { "Drafted" }
        try await waitUntil({ review.phases["b"] == nil }, "Finish the new draft")
        try await Task.sleep(for: .milliseconds(20))
        try require(review.drafts["b"] == "Drafted" && review.errors["b"] == nil && review.phases["b"] == nil,
                    "A stopped draft never overwrites the next one")
        holder.finish()
        print("PASS review session state and replies")
    }

    @MainActor private static func waitUntil(_ condition: () -> Bool, _ message: String) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        try CoreTests.require(condition(), message)
    }

    private static func replies(root: URL) async throws {
        let require = CoreTests.require
        let fake = root.appendingPathComponent("fake-review-cli")
        let script = #"""
        #!/usr/bin/python3
        import sys,json,pathlib
        args=sys.argv[1:]
        with open(pathlib.Path(__file__).with_suffix('.calls'),'a') as f: f.write(json.dumps(args)+'\n')
        if args[:3] == ['api','-X','POST']:
            print(json.dumps({'id':9}))
        else: sys.exit(2)
        """#
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)
        let (fakeGH, ghCalls) = try GitHubAPITests.fakeGH(in: root, name: "fake-review-gh")
        let github = FakeGitHub { request, _ in
            request.query.hasPrefix("mutation")
                ? .init(body: #"{"data":{"addPullRequestReviewThreadReply":{"comment":{"id":"C9"}}}}"#)
                : .init(body: #"{"data":{"repository":{"pullRequest":{"reviewThreads":{"nodes":[]}}}}}"#)
        }
        let api = GitHubAPITests.makeAPI(github, gh: fakeGH)
        let thread = ReviewThread(id: "PRRT_1", path: "a.swift", line: 3, comments: [])
        let repository = RemoteRepository(nameWithOwner: "fixture/app", url: "https://github.com/fixture/app", description: nil)
        let enterprise = RemoteRepository(nameWithOwner: "fixture/app", url: "https://ghe.example.com/fixture/app", description: nil)
        let githubSnapshot = RemoteSnapshot(repository: repository, changeRequest: changeRequest(base: "main"), runs: [], changeRequestError: nil, checksError: nil)
        let gitlab = RemoteSnapshot(hosting: .gitlab, repository: repository, changeRequest: changeRequest(base: "main"), runs: [],
                                    changeRequestError: nil, checksError: nil)
        try await ReviewService.reply("Thanks!\nDone", to: thread, in: githubSnapshot, at: root.path, api: api)
        try await ReviewService.reply("Fixed", to: ReviewThread(id: "abc 1", path: nil, line: nil, comments: []), in: gitlab, at: root.path, executable: fake, api: api)
        _ = try await ReviewService.githubThreads(number: 42, repository: enterprise, at: root.path, api: api)
        let calls = try String(contentsOf: fake.deletingPathExtension().appendingPathExtension("calls"), encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode([String].self, from: Data($0.utf8)) }
        let requests = github.requests
        try require(requests.count == 2 && requests[0].url?.absoluteString == "https://api.github.com/graphql" && requests[0].httpMethod == "POST"
                    && requests[0].query == GitHubReviewThreads.replyMutation && requests[0].variables["thread"] as? String == "PRRT_1"
                    && requests[0].variables["body"] as? String == "Thanks!\nDone", "Reply to a GitHub thread with the GraphQL mutation")
        try require(calls == [["api", "-X", "POST", "projects/:id/merge_requests/42/discussions/abc%201/notes", "-f", "body=Fixed"]],
                    "Reply to a GitLab discussion with a new note")
        try require(requests[1].url?.absoluteString == "https://ghe.example.com/api/graphql" && requests[1].variables["number"] as? Int == 42
                    && requests[1].variables["owner"] as? String == "fixture" && requests[1].variables["name"] as? String == "app"
                    && requests[1].variables["cursor"] == nil && GitHubAPITests.calls(ghCalls).map { $0[3] } == ["github.com", "ghe.example.com"],
                    "Query GitHub Enterprise threads on their host, with that host's token")
        let paged = FakeGitHub { _, index in
            .init(body: index == 0
                  ? #"{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":true,"endCursor":"C1"},"nodes":[]}}}}}"#
                  : #"{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}}}}}"#)
        }
        _ = try await ReviewService.githubThreads(number: 1, repository: repository, at: root.path, api: GitHubAPITests.makeAPI(paged, gh: fakeGH))
        try require(paged.requests.count == 2 && paged.requests[1].variables["cursor"] as? String == "C1", "Review threads follow the cursor to the next page")
        let detached = RemoteSnapshot(repository: repository, changeRequest: nil, runs: [], changeRequestError: nil, checksError: nil)
        do {
            try await ReviewService.reply("x", to: thread, in: detached, at: root.path, api: api)
            throw WorkspaceError(message: "FAIL: reply without a pull request")
        } catch is ReadCommandError {}
        let refused = GitHubAPITests.makeAPI(FakeGitHub { _, _ in .init(status: 403, body: #"{"message":"Resource not accessible by personal access token"}"#) }, gh: fakeGH)
        do {
            try await ReviewService.reply("x", to: thread, in: githubSnapshot, at: root.path, api: refused)
            throw WorkspaceError(message: "FAIL: refused reply")
        } catch let error as GitHubAPIError { try require(error == .forbidden(message: "Resource not accessible by personal access token"), "A refused reply shows GitHub's reason") }
        print("PASS review replies on GitHub and GitLab")
    }

    private static func changeRequest(base: String) -> ChangeRequest {
        ChangeRequest(number: 42, title: "PR", url: "https://github.com/fixture/app/pull/42", state: "OPEN", isDraft: false, headRefName: "feature",
                      headRefOid: "abc", baseRefName: base, reviewDecision: nil, statusCheckRollup: nil)
    }
}

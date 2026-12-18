import Foundation

enum ReviewFeedbackTests {
    static func run() async throws {
        try anchoring()
        try benchmark()
        try await draftsAndRemovals()
        try prompts()
        try checks()
        try await logSessions()
    }

    private static func section(_ patch: String, kind: GitDiffSection.Kind = .unstaged) -> GitDiffSection {
        GitDiffSection(kind: kind, patch: patch)
    }

    private static func anchor(_ line: Int, side: ReviewSide = .new, kind: GitDiffSection.Kind = .unstaged) -> DiffNote.Anchor {
        DiffNote.Anchor(path: "f.swift", section: kind, side: side, line: line)
    }

    private static func anchoring() throws {
        let require = CoreTests.require
        let first = section("@@ -1,3 +1,4 @@\n a\n-b\n+c\n+d\n e\n")
        try require(first.lines.compactMap(\.notePosition).map { "\($0.side.rawValue)\($0.line)" } == ["new1", "old2", "new2", "new3", "new4"],
                    "Number added and context lines on the new side and deleted lines on the old side")
        var notes = DiffNoteSet()
        notes.save("why d?", at: anchor(3), text: "d", quote: "+d")
        notes.save("why b?", at: anchor(2, side: .old), text: "b", quote: "-b")
        try require(notes.count == 2 && notes.ordered.map(\.body) == ["why b?", "why d?"], "List notes by file and line")
        notes.save("edited", at: anchor(3), text: "d", quote: "+d")
        try require(notes.count == 2 && notes[anchor(3)]?.body == "edited", "Saving on an anchored line edits its note")

        let moved = section("@@ -1,5 +1,6 @@\n x\n y\n a\n-b\n+c\n+d\n e\n")
        notes.reanchor(path: "f.swift", sections: [moved], covering: [.unstaged])
        try require(notes[anchor(5)]?.body == "edited" && notes[anchor(4, side: .old)]?.body == "why b?" && notes.outdated.isEmpty,
                    "Re-anchor a note by its text when its line moved, on its own side")
        try require(notes[anchor(5)]?.anchor.line == 5 && notes[anchor(3)] == nil, "A re-anchored note leaves its former line")

        let unrelated = section("@@ -1,1 +1,1 @@\n-q\n+r\n")
        notes.reanchor(path: "other.swift", sections: [unrelated], covering: [.unstaged])
        notes.reanchor(path: "f.swift", sections: [unrelated], covering: [.staged])
        try require(notes.outdated.isEmpty && notes.count == 2, "Leave notes of other files and of sections the diff does not cover")

        notes.reanchor(path: "f.swift", sections: [unrelated], covering: [.unstaged])
        try require(notes.outdated.count == 2 && notes.outdated.allSatisfy(\.isOutdated) && notes.count == 2
                    && notes.outdated.contains { $0.body == "edited" },
                    "Flag a note as outdated when its line is gone, and keep it")
        let outdated = notes.ordered.first { $0.body == "edited" }
        try require(outdated.map { ReviewPrompt.heading(of: $0).hasSuffix("(outdated: this line is no longer in the diff, find the quoted code)") } == true,
                    "An outdated note says so in the prompt")

        notes.reanchor(path: "f.swift", sections: [moved], covering: [.unstaged])
        try require(notes.outdated.isEmpty && notes[anchor(5)]?.body == "edited", "An outdated note finds its line again when it comes back")

        var twins = DiffNoteSet()
        twins.save("one", at: anchor(2), text: "x", quote: "+x")
        twins.save("two", at: anchor(3), text: "x", quote: "+x")
        twins.reanchor(path: "f.swift", sections: [section("@@ -0,0 +1,2 @@\n+x\n+x\n")], covering: [.unstaged])
        try require(twins.count == 2 && twins.outdated.isEmpty && twins[anchor(2)]?.body == "one" && twins[anchor(1)]?.body == "two",
                    "Two notes on identical lines keep distinct lines")
        print("PASS diff note anchoring")
    }

    private static func benchmark() throws {
        let require = CoreTests.require
        let count = 20_000
        var patch = "@@ -1,\(count) +1,\(count + 100) @@\n"
        for index in 0..<count { patch += " line \(index)\n" }
        for index in 0..<100 { patch += "+tail \(index)\n" }
        let before = section(patch)
        var shifted = "@@ -1,\(count) +1,\(count + 150) @@\n"
        for index in 0..<50 { shifted += "+head \(index)\n" }
        shifted += patch.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
        let after = section(shifted)
        var notes = DiffNoteSet()
        for index in stride(from: 0, to: count, by: 100) {
            notes.save("n\(index)", at: anchor(index + 1), text: "line \(index)", quote: " line \(index)")
        }
        let clock = ContinuousClock()
        var changed = notes
        let moveTime = clock.measure { changed.reanchor(path: "f.swift", sections: [after], covering: [.unstaged]) }
        var same = notes
        let sameTime = clock.measure { same.reanchor(path: "f.swift", sections: [before], covering: [.unstaged]) }
        try require(changed.outdated.isEmpty && changed[anchor(51)]?.body == "n0" && changed[anchor(count + 50 - 99)] != nil,
                    "Re-anchor 200 notes on a 20,000-line diff after 50 lines were inserted")
        try require(moveTime < .milliseconds(500) && sameTime < .milliseconds(500), "Re-anchoring 200 notes on a large diff stays fast")
        print("PERF re-anchor 200 notes on \(count) lines: moved \(moveTime), unchanged \(sameTime)")
        print("PASS diff note re-anchoring benchmark")
    }

    @MainActor private static func draftsAndRemovals() async throws {
        let require = CoreTests.require
        let notes = DiffNotes()
        let tree = InspectedWorktree(projectID: UUID(), worktreeID: UUID())
        let other = InspectedWorktree(projectID: tree.projectID, worktreeID: UUID())
        notes.annotate(anchor(3), text: "d", quote: "+d", in: tree)
        try require(notes.isEditing(anchor(3), in: tree) && !notes.isEditing(anchor(3), in: other) && notes.isEmpty,
                    "An empty draft is not a note")
        notes.draftBody = "  check this \n"
        try require(notes.count == 1 && !notes.isEmpty, "A draft with text counts as unsent")
        notes.annotate(anchor(4), text: "e", quote: " e", in: tree)
        try require(notes[tree].count == 1 && notes[tree][anchor(3)]?.body == "check this" && notes.draftBody.isEmpty,
                    "Starting another note keeps the previous draft, trimmed")
        notes.cancelDraft()
        notes.annotate(anchor(3), text: "d", quote: "+d", in: tree)
        try require(notes.draftBody == "check this", "Annotating a noted line edits its note")
        notes.draftBody = "   "
        notes.commitDraft()
        try require(notes[tree].count == 1, "Clearing the text of an edit keeps the note, delete removes it")
        guard let note = notes[tree].ordered.first else { throw WorkspaceError(message: "FAIL: no note") }
        notes.annotate(anchor(9), text: "z", quote: " z", in: other)
        notes.draftBody = "other"
        notes.commitDraft()
        try require(notes.count(lostBy: .worktree(projectID: tree.projectID, worktreeID: tree.worktreeID, name: "t")) == 1
                    && notes.count(lostBy: .project(tree.projectID)) == 2 && notes.count(lostBy: .terminal(UUID())) == 0,
                    "Count the notes a removal would lose")
        notes.remove([note.id], in: tree)
        try require(notes[tree].isEmpty && notes.count == 1, "Delete a note")
        notes.annotate(anchor(5), text: "t", quote: " t", in: tree)
        notes.draftBody = "temporary"
        notes.commitDraft()
        notes.annotate(anchor(5), text: "t", quote: " t", in: tree)
        notes.draftBody = " "
        try require(notes.isEditingExistingNote && notes[tree][anchor(5)] != nil, "Emptying an existing note asks instead of dropping the edit")
        notes.deleteDraftedNote()
        try require(notes[tree][anchor(5)] == nil && notes.draft == nil && !notes.isEditingExistingNote, "Confirming the deletion removes the note and closes the editor")
        notes.annotate(anchor(6), text: "n", quote: " n", in: tree)
        try require(!notes.isEditingExistingNote, "A new note is not an existing one")
        notes.cancelDraft()
        notes.prune(keeping: [tree.worktreeID])
        try require(notes.isEmpty, "Forget the notes of worktrees that no longer exist")
        print("PASS diff note drafts")
    }

    private static func prompts() throws {
        let require = CoreTests.require
        let del = DiffNote(id: UUID(), anchor: anchor(2, side: .old, kind: .committed), text: "b", quote: " a\n-b", body: "Why removed?\nSecond line")
        let add = DiffNote(id: UUID(), anchor: anchor(3), text: "d", quote: "+d", body: "Rename")
        let prompt = ReviewPrompt.notes([del, add], template: " Fix. \n")
        try require(prompt.hasPrefix("Fix.\n\n## 1. `f.swift`, line 2 of the old version (deleted line), branch changes\n\n```diff\n a\n-b\n```\n\nNote:\n> Why removed?\n> Second line")
                    && prompt.contains("## 2. `f.swift`, line 3 of the new version, unstaged changes\n\n```diff\n+d\n```\n\nNote:\n> Rename"),
                    "The notes prompt states each file, side and line, quotes the diff and the note")
        try require(AgentPrompts().diffNotes == AgentPrompts.defaultDiffNotes && AgentPrompts().checkFix == AgentPrompts.defaultCheckFix,
                    "New prompts default to their text")
        let saved = try JSONDecoder().decode(AgentPrompts.self, from: Data(#"{"commit":"c"}"#.utf8))
        var edited = AgentPrompts()
        edited.diffNotes = "N"
        edited.checkFix = "C"
        let round = try JSONDecoder().decode(AgentPrompts.self, from: try JSONEncoder().encode(edited))
        try require(saved.diffNotes == AgentPrompts.defaultDiffNotes && round.diffNotes == "N" && round.checkFix == "C",
                    "Saved prompts default the missing ones and keep edited ones")
        var lines = (0..<400).map { "line \($0)" }.joined(separator: "\n")
        lines = "\u{1B}[31mred\u{1B}[0m\r\n" + lines
        let tail = CheckLog.tail(lines, limit: 300)
        try require(tail.isTruncated && tail.text.hasSuffix("line 399") && tail.text.hasPrefix("line ") && tail.text.count <= 300
                    && !tail.text.contains("\u{1B}") && !CheckLog.tail("short\r\nlog\r\n", limit: 300).isTruncated
                    && CheckLog.tail("a\rb", limit: 300).text == "a\nb", "Keep the end of the log whole lines, without control sequences")
        try require(CheckLog.share(among: 1) == CheckLog.promptBudget && CheckLog.share(among: 100) == CheckLog.minimumShare,
                    "Share the prompt budget between checks")
        print("PASS review feedback prompts")
    }

    private static func checks() throws {
        let require = CoreTests.require
        let repository = RemoteRepository(nameWithOwner: "o/r", url: "https://github.com/o/r", description: nil)
        let github = RemoteSnapshot(repository: repository, changeRequest: nil, runs: [], changeRequestError: nil, checksError: nil, reviewThreads: nil, reviewsError: nil)
        func check(_ url: String?, result: String = "FAILURE") -> RemoteCheck {
            let json = #"{"name":"Build","status":"COMPLETED","conclusion":"\#(result)","workflowName":"CI","detailsUrl":\#(url.map { "\"\($0)\"" } ?? "null")}"#
            return try! JSONDecoder().decode(RemoteCheck.self, from: Data(json.utf8))
        }
        let job = FailedCheck(check("https://github.com/o/r/actions/runs/123/job/456"), commit: "abc", in: github)
        try require(job?.log == .githubRun(repository: "https://github.com/o/r", id: "123", job: "456") && job?.workflow == "CI" && job?.commit == "abc" && job?.logUnavailableReason == nil,
                    "Read a GitHub job address")
        try require(FailedCheck(check("https://github.com/o/r/actions/runs/123"), commit: nil, in: github)?.log == .githubRun(repository: "https://github.com/o/r", id: "123", job: nil)
                    && FailedCheck(check("https://github.com/fork/r/actions/runs/9"), commit: nil, in: github)?.log == .githubRun(repository: "https://github.com/fork/r", id: "9", job: nil)
                    && FailedCheck(check("https://github.com/o/r/actions/runs/12x"), commit: nil, in: github)?.log == .external(host: "github.com")
                    && FailedCheck(check("https://ci.example.com/build/1"), commit: nil, in: github)?.log == .external(host: "ci.example.com")
                    && FailedCheck(check(nil), commit: nil, in: github)?.log == .external(host: nil),
                    "Only a numeric run on the repository host has a readable log")
        try require(FailedCheck(check("https://github.com/o/r/actions/runs/1", result: "SUCCESS"), commit: nil, in: github) == nil
                    && FailedCheck.isFailure("timed_out") && !FailedCheck.isFailure("CANCELLED"), "Only failures are listed")
        let gitlab = RemoteSnapshot(hosting: .gitlab, repository: RemoteRepository(nameWithOwner: "g/s/p", url: "https://gitlab.com/g/s/p", description: nil),
                                    changeRequest: nil, runs: [], changeRequestError: nil, checksError: nil, reviewThreads: nil, reviewsError: nil)
        try require(FailedCheck.log(at: "https://gitlab.com/g/s/p/-/jobs/77", hosting: .gitlab, repository: gitlab.repository) == .gitlabJob(project: "g/s/p", id: "77")
                    && FailedCheck.log(at: "https://gitlab.com/g/s/p/-/pipelines/5", hosting: .gitlab, repository: gitlab.repository)
                    == .gitlabPipeline(project: "g/s/p", id: "5")
                    && FailedCheck.log(at: "https://gitlab.com/g/s/p/-/jobs/x", hosting: .gitlab, repository: gitlab.repository) == .external(host: "gitlab.com"),
                    "Read GitLab job and pipeline addresses")
        let external = FailedCheck(check("https://ci.example.com/build/1"), commit: nil, in: github)
        try require(external?.logUnavailableReason?.contains("ci.example.com") == true, "Say which provider an unreadable check comes from")
        try require(CheckLog.failure("To get started with GitHub CLI, please run: gh auth login", hosting: .github).contains("gh auth login")
                    && CheckLog.failure("HTTP 410: gone", hosting: .github).contains("no longer has this log")
                    && CheckLog.failure("boom", hosting: .gitlab).contains("glab couldn’t fetch the log") && CheckLog.failure("boom", hosting: .gitlab).contains("boom"),
                    "Explain why a log could not be fetched")
        guard let job else { throw WorkspaceError(message: "FAIL: no failed check") }
        guard let external else { throw WorkspaceError(message: "FAIL: no external check") }
        let text = ReviewPrompt.checks([job, external], logs: [job.id: "x\nfailed here"], failures: [external.id: "No log."], template: "Fix")
        try require(text.contains("## 1. Build (failed)") && text.contains("- Workflow: CI") && text.contains("- Commit: abc")
                    && text.contains("- URL: https://github.com/o/r/actions/runs/123/job/456") && text.contains("Failing log:\n```\nx\nfailed here\n```")
                    && text.contains("The failing log isn’t included: No log."), "The checks prompt has the name, workflow, commit, URL and log, or why not")
        try CoreTests.require(CheckLog.strippingControlSequences("section_start:1700:step\r\u{1B}[0K\u{1B}[36;1mRun\u{1B}[0;m\u{1B}(B ok\nsection_end:1701:step\r\u{1B}[0Kdone") == "Run ok\ndone",
                              "Strip GitLab section markers and charset escapes")
        print("PASS failing checks")
    }

    @MainActor private static func logSessions() async throws {
        let require = CoreTests.require
        let repository = RemoteRepository(nameWithOwner: "o/r", url: "https://github.com/o/r", description: nil)
        let github = RemoteSnapshot(repository: repository, changeRequest: nil, runs: [], changeRequestError: nil, checksError: nil, reviewThreads: nil, reviewsError: nil)
        let run = PipelineRun(databaseId: 9, displayTitle: "t", workflowName: "CI", status: "completed", conclusion: "failure", headSha: "a",
                              url: "https://github.com/o/r/actions/runs/9", startedAt: nil, updatedAt: nil)
        guard let failed = FailedCheck(run, in: github) else { throw WorkspaceError(message: "FAIL: no failed run") }
        let review = ReviewSession()
        review.fixChecks([failed], template: "Fix", launch: AgentLaunch()) { _ in "boom\nend" }
        try require(review.checkFix?.isPreparing == true && review.checkFix?.kind == .checks, "The sheet opens while the logs are being fetched")
        for _ in 0..<100 where review.checkFix?.isPreparing == true { try await Task.sleep(for: .milliseconds(10)) }
        try require(review.checkFix?.isPreparing == false && review.checkFix?.prompt.contains("boom\nend") == true && review.checkFix?.notices.isEmpty == true,
                    "The prompt is ready once the log is fetched")
        review.fixChecks([failed], template: "Fix", launch: AgentLaunch()) { _ in throw ReadCommandError(message: "gh isn’t signed in") }
        for _ in 0..<100 where review.checkFix?.isPreparing == true { try await Task.sleep(for: .milliseconds(10)) }
        try require(review.checkFix?.notices.first?.contains("gh isn’t signed in") == true && review.checkFix?.prompt.contains("The failing log isn’t included") == true,
                    "A failed fetch is explained and the check can still be sent")
        review.fixChecks([failed], template: "Fix", launch: AgentLaunch()) { _ in
            try await Task.sleep(for: .seconds(30))
            return "late"
        }
        review.stopFetchingLogs()
        for _ in 0..<100 where review.checkFix?.isPreparing == true { try await Task.sleep(for: .milliseconds(10)) }
        try require(review.checkFix?.isPreparing == false && review.checkFix?.notices.first?.contains("stopped") == true, "Stopping the download still gives a prompt")
        review.closeCheckFix()
        try require(review.checkFix == nil, "Closing the sheet drops the draft")
        print("PASS failing check logs in a session")
    }
}

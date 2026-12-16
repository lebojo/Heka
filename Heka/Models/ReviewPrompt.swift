import Foundation

enum ReviewPrompt {
    static let diffLimit = 24_000

    static func fix(_ threads: [ReviewThread], template: String) -> String {
        let sections = threads.enumerated().map { index, thread in
            "## \(index + 1). " + heading(of: thread) + "\n\n" + transcript(of: thread)
        }
        return ([template.trimmingCharacters(in: .whitespacesAndNewlines)] + sections).joined(separator: "\n\n")
    }

    static func notes(_ notes: [DiffNote], template: String) -> String {
        let sections = notes.enumerated().map { index, note in
            "## \(index + 1). " + heading(of: note) + "\n\n" + fenced(note.quote, language: "diff") + "\n\nNote:\n" + quoted(note.body)
        }
        return ([template.trimmingCharacters(in: .whitespacesAndNewlines)] + sections).joined(separator: "\n\n")
    }

    static func heading(of note: DiffNote) -> String {
        let line = switch note.anchor.side {
        case .new: "line \(note.anchor.line) of the new version"
        case .old: "line \(note.anchor.line) of the old version (deleted line)"
        }
        let changes = switch note.anchor.section {
        case .staged: "staged changes"
        case .unstaged: "unstaged changes"
        case .untracked: "new untracked file"
        case .committed: "branch changes"
        }
        return "`\(note.anchor.path)`, \(line), \(changes)"
            + (note.isOutdated ? " (outdated: this line is no longer in the diff, find the quoted code)" : "")
    }

    static func checks(_ checks: [FailedCheck], logs: [String: String], failures: [String: String], template: String) -> String {
        let share = CheckLog.share(among: logs.count)
        let sections = checks.enumerated().map { index, check in
            var lines = ["## \(index + 1). \(check.name) (failed)", ""]
            if let workflow = check.workflow { lines.append("- Workflow: \(workflow)") }
            if let commit = check.commit { lines.append("- Commit: \(commit)") }
            lines.append("- URL: \(check.url ?? "none")")
            lines.append("")
            if let log = logs[check.id] {
                let tail = CheckLog.tail(log, limit: share)
                lines.append(tail.isTruncated ? "End of the failing log (truncated: only its last \(tail.text.count) characters are shown):"
                             : "Failing log:")
                lines.append(fenced(tail.text))
            } else {
                lines.append("The failing log isn’t included: " + (failures[check.id] ?? "it wasn’t fetched.")
                             + " Read it yourself with `\(check.hosting.cli)` or from the URL.")
            }
            return lines.joined(separator: "\n")
        }
        return ([template.trimmingCharacters(in: .whitespacesAndNewlines)] + sections).joined(separator: "\n\n")
    }

    static func reply(to thread: ReviewThread, diff: String?) -> String {
        var parts = ["""
        Draft a reply to the last comment of this code review thread. Ground it in the thread and in the diff below, \
        and read the code of the repository if you need more context. Answer in the language of the thread, in a few \
        sentences at most. Output only the text of the reply, without any preamble, quotes or signature. \
        Do not modify any file and do not post anything.
        """, "## Thread on " + heading(of: thread), transcript(of: thread)]
        if let diff, !diff.isEmpty {
            let excerpt = String(diff.prefix(diffLimit))
            parts.append("## Diff of the file\n\n```diff\n" + excerpt + (excerpt.count < diff.count ? "\n[…]" : "") + "\n```")
        }
        return parts.joined(separator: "\n\n")
    }

    static func heading(of thread: ReviewThread) -> String {
        let place = thread.location.map { "`\($0)`" + (thread.side == .old ? " (removed line)" : "") } ?? "General comment"
        let isAhead = thread.line != nil && !thread.isOutdated && thread.anchor.map { !$0.isCheckedOut } == true
        return place + (thread.isOutdated ? " (outdated)" : "") + (thread.isResolved ? " (resolved)" : "")
            + (isAhead ? " (line numbered on the remote head, which differs from the local HEAD)" : "")
    }

    private static func transcript(of thread: ReviewThread) -> String {
        thread.comments.map { comment in
            "**@\(comment.author)**" + (comment.url.map { " (\($0))" } ?? "") + ":\n"
                + quoted(comment.body)
        }.joined(separator: "\n\n")
    }

    private static func fenced(_ text: String, language: String = "") -> String {
        var longest = 0, run = 0
        for character in text { run = character == "`" ? run + 1 : 0; longest = max(longest, run) }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return fence + language + "\n" + text + "\n" + fence
    }

    private static func quoted(_ text: String) -> String {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { "> " + $0 }.joined(separator: "\n")
    }
}

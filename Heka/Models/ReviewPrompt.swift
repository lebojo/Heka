import Foundation

enum ReviewPrompt {
    static let diffLimit = 24_000

    static func fix(_ threads: [ReviewThread], template: String) -> String {
        let sections = threads.enumerated().map { index, thread in
            "## \(index + 1). " + heading(of: thread) + "\n\n" + transcript(of: thread)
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
                + comment.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { "> " + $0 }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

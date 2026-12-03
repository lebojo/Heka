import Foundation

enum ReviewSide: String, Codable, Sendable {
    case old, new
}

struct ReviewComment: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let author: String
    let body: String
    let createdAt: Date?
    let url: String?

    var formattedBody: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: body, options: options)) ?? AttributedString(body)
    }

    var excerpt: String {
        body.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
    }

    func shortened(to length: Int) -> ReviewComment {
        guard body.count > length else { return self }
        return ReviewComment(id: id, author: author, body: body.prefix(length) + "…", createdAt: createdAt, url: url)
    }
}

struct ReviewAnchor: Codable, Equatable, Sendable {
    let remoteHead: String
    let localHead: String?

    var isCheckedOut: Bool { !remoteHead.isEmpty && remoteHead == localHead }
}

struct ReviewThread: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let path: String?
    let line: Int?
    var side: ReviewSide = .new
    var isResolved = false
    var isOutdated = false
    var anchor: ReviewAnchor?
    var comments: [ReviewComment]

    var focusLine: Int? { isOutdated || anchor?.isCheckedOut != true ? nil : line }
    var isOnOtherCommit: Bool { line != nil && !isOutdated && anchor?.isCheckedOut != true }
    var latest: ReviewComment? { comments.last }
    var opener: ReviewComment? { comments.first }
    var location: String? {
        guard let path else { return nil }
        return line.map { "\(path):\($0)" } ?? path
    }
    var url: String? { latest?.url ?? opener?.url }

    var change: GitChange? {
        path.map { GitChange(path: $0, originalPath: nil, indexStatus: "M", worktreeStatus: " ") }
    }

    func anchored(at remoteHead: String, localHead: String?) -> ReviewThread {
        var thread = self
        thread.anchor = ReviewAnchor(remoteHead: remoteHead, localHead: localHead)
        return thread
    }

    func reanchored(localHead: String?) -> ReviewThread {
        guard let anchor else { return self }
        return anchored(at: anchor.remoteHead, localHead: localHead)
    }

    func shortened(to length: Int) -> ReviewThread {
        var thread = self
        thread.comments = comments.map { $0.shortened(to: length) }
        return thread
    }

    static func ordered(_ threads: [ReviewThread]) -> [ReviewThread] {
        threads.filter { !$0.comments.isEmpty }.enumerated()
            .sorted { ($0.element.isResolved ? 1 : 0, $0.offset) < ($1.element.isResolved ? 1 : 0, $1.offset) }
            .map(\.element)
    }
}

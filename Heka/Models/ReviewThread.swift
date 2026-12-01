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
}

struct ReviewThread: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let path: String?
    let line: Int?
    var side: ReviewSide = .new
    var isResolved = false
    var isOutdated = false
    let comments: [ReviewComment]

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

    static func ordered(_ threads: [ReviewThread]) -> [ReviewThread] {
        threads.filter { !$0.comments.isEmpty }.enumerated()
            .sorted { ($0.element.isResolved ? 1 : 0, $0.offset) < ($1.element.isResolved ? 1 : 0, $1.offset) }
            .map(\.element)
    }
}

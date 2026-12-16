import Foundation

enum FileOpenRoute: Equatable, Sendable {
    case markdown
    case rich
    case editor
    case text

    static func decide(isMarkdown: Bool, rich: RichPreviewKind?, canEdit: Bool) -> FileOpenRoute {
        if isMarkdown { .markdown }
        else if rich != nil { .rich }
        else if canEdit { .editor }
        else { .text }
    }
}

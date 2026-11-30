import Foundation

enum MarkdownEditorMode: String, CaseIterable, Identifiable, Sendable {
    case preview, split, edit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preview: String(localized: "Preview")
        case .split: String(localized: "Editor and Preview")
        case .edit: String(localized: "Editor")
        }
    }

    var symbol: String {
        switch self {
        case .preview: "doc.richtext"
        case .split: "rectangle.split.2x1"
        case .edit: "chevron.left.forwardslash.chevron.right"
        }
    }

    var showsEditor: Bool { self != .preview }
    var showsPreview: Bool { self != .edit }
}

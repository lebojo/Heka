import Foundation

extension PaneContent {
    var title: String {
        switch self {
        case .diff(let pane): URL(fileURLWithPath: pane.path).lastPathComponent
        case .file(let pane): URL(fileURLWithPath: pane.path).lastPathComponent
        case .unsupported: String(localized: "Unsupported Pane")
        }
    }

    var systemImage: String {
        switch self {
        case .diff: "plus.forwardslash.minus"
        case .file: "doc.text"
        case .unsupported: "questionmark.square.dashed"
        }
    }

    var path: String? {
        switch self {
        case .diff(let pane): pane.path
        case .file(let pane): pane.path
        case .unsupported: nil
        }
    }
}

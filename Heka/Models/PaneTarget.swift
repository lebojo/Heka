import Foundation

enum PaneTarget: Equatable, Sendable {
    case file(URL)
    case diff(path: String, isStaged: Bool)

    var title: String {
        switch self {
        case .file(let url): url.lastPathComponent
        case .diff(let path, _): URL(fileURLWithPath: path).lastPathComponent
        }
    }

    var systemImage: String {
        switch self {
        case .file: "doc.text"
        case .diff: "plus.forwardslash.minus"
        }
    }

    func content(in root: String) -> PaneContent {
        switch self {
        case .file(let url): .file(FilePane(path: FilePane.path(of: url, in: root)))
        case .diff(let path, let isStaged): .diff(DiffPane(path: path, isStaged: isStaged))
        }
    }
}

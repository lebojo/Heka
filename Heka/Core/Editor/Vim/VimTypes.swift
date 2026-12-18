import Foundation

@MainActor protocol VimBuffer: AnyObject {
    var text: NSString { get }
    var cursor: Int { get set }
    var selection: NSRange { get set }
    func replace(_ range: NSRange, with string: String)
    func undo()
    func redo()
}

enum VimMode: Equatable, Sendable {
    case normal, insert, visual, visualLine

    var title: String {
        switch self {
        case .normal: "NORMAL"
        case .insert: "INSERT"
        case .visual: "VISUAL"
        case .visualLine: "V-LINE"
        }
    }

    var isVisual: Bool { self == .visual || self == .visualLine }
}

enum VimKey: Equatable, Sendable {
    case character(Character)
    case escape
    case enter
    case backspace
    case control(Character)
}

enum VimEvent: Equatable, Sendable {
    case write
    case quit(force: Bool)
    case writeAndQuit
}

struct VimResult: Equatable, Sendable {
    var isHandled: Bool
    var events: [VimEvent] = []
}

extension VimKey {
    static func keys(_ text: String) -> [VimKey] {
        text.map { $0 == "\n" ? .enter : .character($0) }
    }
}

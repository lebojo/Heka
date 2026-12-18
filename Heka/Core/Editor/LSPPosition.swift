import Foundation

struct LSPPosition: Equatable, Hashable, Sendable {
    var line: Int
    var character: Int
}

struct LSPRange: Equatable, Hashable, Sendable {
    var start: LSPPosition
    var end: LSPPosition
}

struct LSPLocation: Equatable, Hashable, Sendable {
    let url: URL
    let range: LSPRange
}

extension LineIndex {
    func position(at offset: Int) -> LSPPosition {
        let line = line(at: offset)
        return LSPPosition(line: line - 1, character: offset - starts[line - 1])
    }

    func offset(of position: LSPPosition, length: Int) -> Int {
        guard position.line >= 0, position.line < starts.count else { return position.line < 0 ? 0 : length }
        let start = starts[position.line]
        let end = position.line + 1 < starts.count ? starts[position.line + 1] - 1 : length
        return start + min(max(position.character, 0), max(end - start, 0))
    }
}

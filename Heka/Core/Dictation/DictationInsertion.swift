import Foundation

enum DictationInsertion {
    struct Edit: Equatable {
        let text: String
        let caret: Int
    }

    static func normalized(_ text: String) -> String {
        let scalars = text.unicodeScalars.map { scalar -> Character in
            scalar.properties.generalCategory == .control || scalar.properties.isWhitespace ? " " : Character(scalar)
        }
        return String(scalars).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    static func terminalInput(_ text: String, joiner: String = " ") -> String {
        normalized(text) + joiner
    }

    private static func clamped(_ range: Range<String.Index>?, in text: String) -> Range<String.Index> {
        guard let range else { return text.endIndex..<text.endIndex }
        let lower = min(max(range.lowerBound, text.startIndex), text.endIndex)
        let upper = min(max(range.upperBound, lower), text.endIndex)
        return lower..<upper
    }

    static func inserting(_ text: String, into existing: String, at range: Range<String.Index>?, joiner: String = " ") -> Edit {
        let insertion = normalized(text)
        let range = clamped(range, in: existing)
        guard !insertion.isEmpty else { return Edit(text: existing, caret: existing.distance(from: existing.startIndex, to: range.upperBound)) }
        let before = existing[..<range.lowerBound]
        let after = existing[range.upperBound...]
        let leading = !joiner.isEmpty && before.last.map { !$0.isWhitespace } == true ? " " : ""
        let trailing = !joiner.isEmpty && after.first.map { !$0.isWhitespace } == true ? " " : ""
        let inserted = leading + insertion + trailing
        let result = String(before) + inserted + String(after)
        return Edit(text: result, caret: before.count + leading.count + insertion.count)
    }
}

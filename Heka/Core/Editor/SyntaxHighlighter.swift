import Foundation

enum SyntaxHighlighter {
    static let lookbehindLines = 100
    static let maximumRegion = 60_000
    static let marginLines = 40

    static func tokens(in text: NSString, visible: NSRange, language: EditorLanguage) -> [SessionCodeTokens.Token] {
        guard SessionCodeTokens.family(of: language.tokenizer) != nil else { return [] }
        let region = region(in: text, visible: visible)
        guard region.length > 0 else { return [] }
        let code = text.substring(with: region)
        return SessionCodeTokens.parse(code, language: language.tokenizer).compactMap { token in
            let shifted = NSRange(location: token.range.location + region.location, length: token.range.length)
            guard NSIntersectionRange(shifted, visible).length > 0 else { return nil }
            return SessionCodeTokens.Token(range: shifted, kind: token.kind)
        }
    }

    static func margin(in text: NSString, around visible: NSRange) -> NSRange {
        var start = visible.location
        var end = visible.upperBound
        for _ in 0..<marginLines {
            if start > 0 { start = text.lineRange(for: NSRange(location: start - 1, length: 0)).location }
            if end < text.length { end = text.lineRange(for: NSRange(location: end, length: 0)).upperBound }
        }
        return text.lineRange(for: NSRange(location: start, length: max(min(end, text.length) - start, 0)))
    }

    static func region(in text: NSString, visible: NSRange) -> NSRange {
        let bounded = NSIntersectionRange(visible, NSRange(location: 0, length: text.length))
        var start = bounded.location
        for _ in 0..<lookbehindLines where start > 0 {
            start = text.lineRange(for: NSRange(location: start - 1, length: 0)).location
        }
        start = max(start, bounded.location - maximumRegion)
        let end = min(text.length, text.lineRange(for: NSRange(location: bounded.upperBound, length: 0)).upperBound,
                      bounded.upperBound + maximumRegion)
        guard end > start else { return NSRange(location: bounded.location, length: 0) }
        return NSRange(location: start, length: end - start)
    }
}

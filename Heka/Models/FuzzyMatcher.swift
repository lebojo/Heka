import Foundation

struct FuzzyText: Equatable, Sendable {
    let units: [UInt16]

    init(_ string: String) {
        units = Array(string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf16)
    }
}

struct FuzzyMatcher {
    private enum Score {
        static let match: Int32 = 16
        static let wordStart: Int32 = 24
        static let consecutive: Int32 = 20
        static let textStart: Int32 = 8
        static let unmatched = Int32.min / 2
        static let longestPenalizedText = 64
    }

    private static let space: UInt16 = 32

    private let tokens: [[UInt16]]
    private var ending: [Int32] = []
    private var best: [Int32] = []

    var isEmpty: Bool { tokens.isEmpty }

    init(query: String) {
        tokens = FuzzyText(query).units.split(separator: Self.space).map { Array($0) }
    }

    mutating func score(_ text: FuzzyText) -> Int? {
        var total = 0
        for index in tokens.indices {
            guard let score = score(tokens[index], in: text.units) else { return nil }
            total += Int(score)
        }
        return total
    }

    private mutating func score(_ token: [UInt16], in text: [UInt16]) -> Int32? {
        guard token.count <= text.count, Self.isSubsequence(token, of: text) else { return nil }
        if ending.count < text.count {
            ending = [Int32](repeating: Score.unmatched, count: text.count)
            best = ending
        }
        return token.withUnsafeBufferPointer { token in
            text.withUnsafeBufferPointer { text in
                ending.withUnsafeMutableBufferPointer { ending in
                    best.withUnsafeMutableBufferPointer { best in
                        Self.alignment(of: token, in: text, ending: ending, best: best)
                    }
                }
            }
        }
    }

    private static func isSubsequence(_ token: [UInt16], of text: [UInt16]) -> Bool {
        var matched = 0
        for unit in text where unit == token[matched] {
            matched += 1
            if matched == token.count { return true }
        }
        return false
    }

    private static func alignment(of token: UnsafeBufferPointer<UInt16>, in text: UnsafeBufferPointer<UInt16>,
                                  ending: UnsafeMutableBufferPointer<Int32>, best: UnsafeMutableBufferPointer<Int32>) -> Int32 {
        for tokenIndex in token.indices {
            var previousEnding = Score.unmatched
            var previousBest = Score.unmatched
            var rowBest = Score.unmatched
            for textIndex in text.indices {
                let aboveEnding = ending[textIndex]
                let aboveBest = best[textIndex]
                var value = Score.unmatched
                if text[textIndex] == token[tokenIndex] {
                    let bonus = startBonus(at: textIndex, in: text)
                    if tokenIndex == 0 {
                        value = Score.match + bonus
                    } else {
                        let afterGap = previousBest > Score.unmatched ? previousBest + Score.match + bonus : Score.unmatched
                        let adjacent = previousEnding > Score.unmatched
                            ? previousEnding + Score.match + max(Score.consecutive, bonus) : Score.unmatched
                        value = max(afterGap, adjacent)
                    }
                }
                ending[textIndex] = value
                rowBest = max(rowBest, value)
                best[textIndex] = rowBest
                previousEnding = aboveEnding
                previousBest = aboveBest
            }
        }
        return best[text.count - 1] - Int32(min(text.count, Score.longestPenalizedText))
    }

    private static func startBonus(at index: Int, in text: UnsafeBufferPointer<UInt16>) -> Int32 {
        guard index > 0 else { return Score.wordStart + Score.textStart }
        return isWordCharacter(text[index - 1]) ? 0 : Score.wordStart
    }

    private static func isWordCharacter(_ unit: UInt16) -> Bool {
        unit >= 128 || (unit >= 97 && unit <= 122) || (unit >= 48 && unit <= 57)
    }
}

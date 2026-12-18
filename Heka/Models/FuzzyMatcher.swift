import Foundation

struct FuzzyText: Equatable, Sendable {
    let units: [UInt16]
    let letters: UInt64

    init(_ string: String) {
        units = Array(string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf16)
        letters = Self.letters(of: units)
    }

    static func letters(of units: some Sequence<UInt16>) -> UInt64 {
        var letters: UInt64 = 0
        for unit in units { letters |= 1 << UInt64(unit & 63) }
        return letters
    }
}

struct FuzzyMatcher {
    private enum Score {
        static let match = 16
        static let wordStart = 24
        static let consecutive = 20
        static let textStart = 8
        static let longestPenalizedText = 64
    }

    private static let space: UInt16 = 32

    private let tokens: [[UInt16]]
    private let tokenLetters: [UInt64]
    private var positions: [Int]

    var isEmpty: Bool { tokens.isEmpty }

    init(query: String) {
        tokens = FuzzyText(query).units.split(separator: Self.space).map { Array($0) }
        tokenLetters = tokens.map { FuzzyText.letters(of: $0) }
        positions = [Int](repeating: 0, count: tokens.map(\.count).max() ?? 0)
    }

    mutating func score(_ text: FuzzyText) -> Int? {
        var total = 0
        for index in tokens.indices {
            guard tokenLetters[index] & ~text.letters == 0, let score = score(tokens[index], in: text.units) else { return nil }
            total += score
        }
        return total
    }

    private mutating func score(_ token: [UInt16], in text: [UInt16]) -> Int? {
        token.withUnsafeBufferPointer { token in
            text.withUnsafeBufferPointer { text in
                positions.withUnsafeMutableBufferPointer { positions in
                    Self.score(token, in: text, positions: positions)
                }
            }
        }
    }

    private static func score(_ token: UnsafeBufferPointer<UInt16>, in text: UnsafeBufferPointer<UInt16>,
                              positions: UnsafeMutableBufferPointer<Int>) -> Int? {
        var matched = 0
        var end = -1
        for index in text.indices where text[index] == token[matched] {
            matched += 1
            if matched == token.count {
                end = index
                break
            }
        }
        guard end >= 0 else { return nil }
        var index = end
        for tokenIndex in token.indices.reversed() {
            while text[index] != token[tokenIndex] { index -= 1 }
            positions[tokenIndex] = index
            index -= 1
        }
        var total = 0
        for tokenIndex in token.indices {
            let position = positions[tokenIndex]
            let bonus = startBonus(at: position, in: text)
            let isAdjacent = tokenIndex > 0 && positions[tokenIndex - 1] == position - 1
            total += Score.match + (isAdjacent ? max(Score.consecutive, bonus) : bonus)
        }
        return total - min(text.count, Score.longestPenalizedText)
    }

    private static func startBonus(at index: Int, in text: UnsafeBufferPointer<UInt16>) -> Int {
        guard index > 0 else { return Score.wordStart + Score.textStart }
        return isWordCharacter(text[index - 1]) ? 0 : Score.wordStart
    }

    private static func isWordCharacter(_ unit: UInt16) -> Bool {
        unit >= 128 || (unit >= 97 && unit <= 122) || (unit >= 48 && unit <= 57)
    }
}

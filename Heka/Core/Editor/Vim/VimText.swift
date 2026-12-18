import Foundation

enum VimText {
    static func lineStart(_ text: NSString, _ index: Int) -> Int {
        text.lineRange(for: NSRange(location: min(max(index, 0), text.length), length: 0)).location
    }

    static func lineEnd(_ text: NSString, _ index: Int) -> Int {
        let range = text.lineRange(for: NSRange(location: min(max(index, 0), text.length), length: 0))
        let end = range.location + range.length
        return end > range.location && text.character(at: end - 1) == 0x0A ? end - 1 : end
    }

    static func lineEndWithBreak(_ text: NSString, _ index: Int) -> Int {
        text.lineRange(for: NSRange(location: min(max(index, 0), text.length), length: 0)).upperBound
    }

    static func firstNonBlank(_ text: NSString, _ index: Int) -> Int {
        var position = lineStart(text, index)
        let end = lineEnd(text, index)
        while position < end, text.character(at: position) == 0x20 || text.character(at: position) == 0x09 { position += 1 }
        return position
    }

    static func lastCharacter(_ text: NSString, _ index: Int) -> Int {
        let start = lineStart(text, index), end = lineEnd(text, index)
        return end > start ? previous(text, end) : start
    }

    static func next(_ text: NSString, _ index: Int) -> Int {
        guard index < text.length else { return text.length }
        return NSMaxRange(text.rangeOfComposedCharacterSequence(at: index))
    }

    static func previous(_ text: NSString, _ index: Int) -> Int {
        guard index > 0 else { return 0 }
        return text.rangeOfComposedCharacterSequence(at: index - 1).location
    }

    static func characterClass(_ unit: unichar) -> Int {
        if unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D { return 0 }
        if unit == 0x5F { return 2 }
        guard let scalar = Unicode.Scalar(unit) else { return 2 }
        return CharacterSet.alphanumerics.contains(scalar) ? 2 : 1
    }

    static func isEmptyLine(_ text: NSString, _ index: Int) -> Bool {
        index < text.length && text.character(at: index) == 0x0A && (index == 0 || text.character(at: index - 1) == 0x0A)
    }

    static func wordForward(_ text: NSString, from start: Int) -> Int {
        var index = start
        guard index < text.length else { return text.length }
        let current = characterClass(text.character(at: index))
        if current != 0 {
            while index < text.length, characterClass(text.character(at: index)) == current { index = next(text, index) }
        } else if !(text.character(at: index) == 0x0A) {
            while index < text.length, characterClass(text.character(at: index)) == 0, text.character(at: index) != 0x0A { index += 1 }
        } else {
            index = next(text, index)
        }
        while index < text.length, characterClass(text.character(at: index)) == 0 {
            if isEmptyLine(text, index) { break }
            index += 1
        }
        return index
    }

    static func wordEnd(_ text: NSString, from start: Int) -> Int {
        var index = next(text, start)
        while index < text.length, characterClass(text.character(at: index)) == 0 { index += 1 }
        guard index < text.length else { return max(text.length - 1, 0) }
        let current = characterClass(text.character(at: index))
        while next(text, index) < text.length, characterClass(text.character(at: next(text, index))) == current { index = next(text, index) }
        return index
    }

    static func endOfCurrentWord(_ text: NSString, from start: Int) -> Int {
        guard start < text.length else { return start }
        let current = characterClass(text.character(at: start))
        var index = start
        while next(text, index) < text.length, characterClass(text.character(at: next(text, index))) == current { index = next(text, index) }
        return index
    }

    static func wordBack(_ text: NSString, from start: Int) -> Int {
        var index = previous(text, start)
        while index > 0, characterClass(text.character(at: index)) == 0, !isEmptyLine(text, index) { index = previous(text, index) }
        guard index < text.length, characterClass(text.character(at: index)) != 0 else { return index }
        let current = characterClass(text.character(at: index))
        while index > 0, characterClass(text.character(at: previous(text, index))) == current { index = previous(text, index) }
        return index
    }

    static func find(_ text: NSString, kind: Character, character: Character, count: Int, from cursor: Int, repeating: Bool) -> Int? {
        let wanted = Array(String(character).utf16)
        guard wanted.count == 1 else { return nil }
        let start = lineStart(text, cursor), end = lineEnd(text, cursor)
        var remaining = count
        let forward = kind == "f" || kind == "t"
        var index = cursor
        let skip = repeating && (kind == "t" || kind == "T") ? 2 : 1
        index = forward ? index + skip : index - skip
        while forward ? index < end : index >= start {
            if text.character(at: index) == wanted[0] {
                remaining -= 1
                if remaining == 0 {
                    switch kind {
                    case "t": return index - 1
                    case "T": return index + 1
                    default: return index
                    }
                }
            }
            index += forward ? 1 : -1
        }
        return nil
    }

    static func search(_ text: NSString, pattern: String, from cursor: Int, forward: Bool) -> Int? {
        guard !pattern.isEmpty, text.length > 0 else { return nil }
        if forward {
            let begin = min(next(text, cursor), text.length)
            let after = text.range(of: pattern, options: [], range: NSRange(location: begin, length: text.length - begin))
            if after.location != NSNotFound { return after.location }
            let wrapped = text.range(of: pattern, options: [], range: NSRange(location: 0, length: min(NSMaxRange(NSRange(location: cursor, length: pattern.utf16.count)), text.length)))
            return wrapped.location == NSNotFound ? nil : wrapped.location
        }
        let before = text.range(of: pattern, options: .backwards, range: NSRange(location: 0, length: cursor))
        if before.location != NSNotFound { return before.location }
        let wrapped = text.range(of: pattern, options: .backwards, range: NSRange(location: cursor, length: text.length - cursor))
        return wrapped.location == NSNotFound ? nil : wrapped.location
    }

    static func wordObject(_ text: NSString, at cursor: Int, around: Bool) -> NSRange? {
        guard text.length > 0, cursor < text.length, text.character(at: cursor) != 0x0A else { return nil }
        let current = characterClass(text.character(at: cursor))
        var lower = cursor, upper = cursor
        let start = lineStart(text, cursor), end = lineEnd(text, cursor)
        while lower > start, characterClass(text.character(at: lower - 1)) == current { lower -= 1 }
        while upper + 1 < end, characterClass(text.character(at: upper + 1)) == current { upper += 1 }
        upper += 1
        guard around else { return NSRange(location: lower, length: upper - lower) }
        if current == 0 {
            var extended = upper
            let following = extended < end ? characterClass(text.character(at: extended)) : 0
            while extended < end, characterClass(text.character(at: extended)) == following, following != 0 { extended += 1 }
            return NSRange(location: lower, length: extended - lower)
        }
        var trailing = upper
        while trailing < end, characterClass(text.character(at: trailing)) == 0 { trailing += 1 }
        if trailing > upper { return NSRange(location: lower, length: trailing - lower) }
        var leading = lower
        while leading > start, characterClass(text.character(at: leading - 1)) == 0 { leading -= 1 }
        return NSRange(location: leading, length: upper - leading)
    }

    static func quoteObject(_ text: NSString, at cursor: Int, quote: Character, around: Bool) -> NSRange? {
        guard let mark = String(quote).utf16.first else { return nil }
        let start = lineStart(text, cursor), end = lineEnd(text, cursor)
        var marks: [Int] = []
        var index = start
        while index < end {
            if text.character(at: index) == 0x5C { index += 2; continue }
            if text.character(at: index) == mark { marks.append(index) }
            index += 1
        }
        var pairs: [(Int, Int)] = []
        var position = 0
        while position + 1 < marks.count { pairs.append((marks[position], marks[position + 1])); position += 2 }
        guard let pair = pairs.first(where: { $0.0 <= cursor && cursor <= $0.1 }) ?? pairs.first(where: { $0.0 > cursor }) else { return nil }
        return around ? NSRange(location: pair.0, length: pair.1 - pair.0 + 1) : NSRange(location: pair.0 + 1, length: pair.1 - pair.0 - 1)
    }

    static func bracketObject(_ text: NSString, at cursor: Int, open: Character, close: Character, around: Bool) -> NSRange? {
        guard let opening = String(open).utf16.first, let closing = String(close).utf16.first, text.length > 0 else { return nil }
        var depth = 0
        var lower = min(cursor, text.length - 1)
        var found = false
        if text.character(at: lower) == opening { found = true } else {
            while lower >= 0 {
                let unit = text.character(at: lower)
                if unit == closing, lower != cursor { depth += 1 }
                if unit == opening {
                    if depth == 0 { found = true; break }
                    depth -= 1
                }
                lower -= 1
            }
        }
        guard found else { return nil }
        depth = 0
        var upper = lower + 1
        while upper < text.length {
            let unit = text.character(at: upper)
            if unit == opening { depth += 1 }
            if unit == closing {
                if depth == 0 { break }
                depth -= 1
            }
            upper += 1
        }
        guard upper < text.length else { return nil }
        return around ? NSRange(location: lower, length: upper - lower + 1) : NSRange(location: lower + 1, length: upper - lower - 1)
    }
}

import Foundation

struct TextEdit: Equatable, Sendable {
    let range: NSRange
    let replacement: String
    let selection: NSRange

    static func indent(_ text: NSString, selection: NSRange, indentation: TextFileFormat.Indentation) -> TextEdit {
        if selection.length == 0 {
            let column = selection.location - text.lineRange(for: selection).location
            let insertion: String
            switch indentation {
            case .tabs: insertion = "\t"
            case .spaces(let width): insertion = String(repeating: " ", count: width - column % width)
            }
            return TextEdit(range: selection, replacement: insertion, selection: NSRange(location: selection.location + insertion.utf16.count, length: 0))
        }
        return mapLines(text, selection: selection) { $0.isEmpty ? $0 : indentation.unit + $0 }
    }

    static func outdent(_ text: NSString, selection: NSRange, indentation: TextFileFormat.Indentation) -> TextEdit {
        let width = indentation.width
        return mapLines(text, selection: selection) { line in
            if line.hasPrefix("\t") { return String(line.dropFirst()) }
            let spaces = min(width, line.prefix { $0 == " " }.count)
            return String(line.dropFirst(spaces))
        }
    }

    static func toggleComment(_ text: NSString, selection: NSRange, prefix: String) -> TextEdit {
        let lines = lineTexts(text, selection: selection).0
        let marked = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let commented = !marked.isEmpty && marked.allSatisfy { $0.drop { $0 == " " || $0 == "\t" }.hasPrefix(prefix) }
        return mapLines(text, selection: selection) { line in
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return line }
            let indent = line.prefix { $0 == " " || $0 == "\t" }
            let body = line.dropFirst(indent.count)
            if commented {
                let stripped = body.dropFirst(prefix.count)
                return String(indent) + (stripped.hasPrefix(" ") ? stripped.dropFirst() : stripped)
            }
            return String(indent) + prefix + " " + body
        }
    }

    static func newline(_ text: NSString, at location: Int, indentation: TextFileFormat.Indentation, colonOpensBlock: Bool = false) -> TextEdit {
        let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
        let line = text.substring(with: NSRange(location: lineStart, length: location - lineStart))
        let lead = String(line.prefix { $0 == " " || $0 == "\t" })
        let opensBlock = location > 0 && (colonOpensBlock ? "{([:" : "{([").utf16.contains(text.character(at: location - 1))
        let extra = opensBlock ? indentation.unit : ""
        let insertion = "\n" + lead + extra
        return TextEdit(range: NSRange(location: location, length: 0), replacement: insertion,
                        selection: NSRange(location: location + insertion.utf16.count, length: 0))
    }

    private static func lineTexts(_ text: NSString, selection: NSRange) -> ([String], NSRange) {
        var effective = selection
        if selection.length > 0, text.character(at: selection.upperBound - 1) == 0x0A { effective.length -= 1 }
        let range = text.lineRange(for: effective)
        let block = text.substring(with: range)
        var lines = block.components(separatedBy: "\n")
        if block.hasSuffix("\n") { lines.removeLast() }
        return (lines, range)
    }

    private static func mapLines(_ text: NSString, selection: NSRange, _ transform: (String) -> String) -> TextEdit {
        let (lines, range) = lineTexts(text, selection: selection)
        let hasNewline = text.substring(with: range).hasSuffix("\n")
        let replacement = lines.map(transform).joined(separator: "\n") + (hasNewline ? "\n" : "")
        let end = range.location + replacement.utf16.count - (hasNewline ? 1 : 0)
        if selection.length == 0 {
            let caret = min(max(selection.location + replacement.utf16.count - range.length, range.location), end)
            return TextEdit(range: range, replacement: replacement, selection: NSRange(location: caret, length: 0))
        }
        return TextEdit(range: range, replacement: replacement,
                        selection: NSRange(location: range.location, length: max(0, end - range.location)))
    }
}

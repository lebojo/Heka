import Foundation

struct TextFileFormat: Equatable, Sendable {
    enum LineEnding: Sendable { case lf, crlf }

    enum Indentation: Equatable, Sendable {
        case tabs
        case spaces(Int)

        var unit: String {
            switch self {
            case .tabs: "\t"
            case .spaces(let count): String(repeating: " ", count: count)
            }
        }

        var width: Int {
            switch self {
            case .tabs: 4
            case .spaces(let count): count
            }
        }
    }

    static let sampledLines = 400

    let lineEnding: LineEnding
    let indentation: Indentation

    init(_ text: String) {
        lineEnding = Self.lineEnding(of: text)
        indentation = Self.indentation(of: text)
    }

    func normalized(_ text: String) -> String {
        lineEnding == .crlf ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
    }

    func restored(_ text: String) -> String {
        lineEnding == .crlf ? normalized(text).replacingOccurrences(of: "\n", with: "\r\n") : text
    }

    private static func lineEnding(of text: String) -> LineEnding {
        var sawCRLF = false
        var previous: UInt8 = 0
        for byte in text.utf8 {
            if byte == 0x0A {
                if previous != 0x0D { return .lf }
                sawCRLF = true
            }
            previous = byte
        }
        return sawCRLF ? .crlf : .lf
    }

    private static func indentation(of text: String) -> Indentation {
        var tabs = 0
        var smallest = Int.max
        var sampled = 0
        for line in text.utf8.split(separator: 0x0A, maxSplits: sampledLines * 4, omittingEmptySubsequences: true) {
            guard sampled < sampledLines else { break }
            guard let first = line.first, first == 0x09 || first == 0x20 else { continue }
            sampled += 1
            if first == 0x09 { tabs += 1; continue }
            let width = line.prefix { $0 == 0x20 }.count
            if width < line.count, width > 1 { smallest = min(smallest, width) }
        }
        let spaces = sampled - tabs
        if tabs > spaces { return .tabs }
        guard smallest != Int.max else { return .spaces(4) }
        return .spaces(smallest >= 8 ? 8 : (smallest >= 3 ? 4 : 2))
    }
}

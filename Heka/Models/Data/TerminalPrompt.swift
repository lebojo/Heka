import Foundation

struct TerminalPrompt: Codable, Equatable, Sendable {
    struct Option: Codable, Equatable, Sendable, Identifiable {
        let number: Int
        let label: String
        let isSelected: Bool

        var id: Int { number }
    }

    enum Key: CaseIterable {
        case up, down, enter, escape

        var bytes: Data {
            switch self {
            case .up: Data("\u{1b}[A".utf8)
            case .down: Data("\u{1b}[B".utf8)
            case .enter: Data([13])
            case .escape: Data([27])
            }
        }

        var title: LocalizedStringResource {
            switch self {
            case .up: "Previous Choice"
            case .down: "Next Choice"
            case .enter: "Confirm"
            case .escape: "Cancel"
            }
        }

        var symbol: String {
            switch self {
            case .up: "chevron.up"
            case .down: "chevron.down"
            case .enter: "return"
            case .escape: "escape"
            }
        }
    }

    static let maximumLines = 16
    private static let selectionMarks: Set<Character> = ["❯", "›", ">", "▶", "→"]
    private static let frameCharacters = CharacterSet(charactersIn: "│┃║╭╮╰╯─━═┌┐└┘├┤┬┴┼╌╍┄┅ ")

    let lines: [String]
    let options: [Option]

    init(lines: [String], options: [Option]) {
        self.lines = lines
        self.options = options
    }

    init?(screen: [String], isWaiting: Bool) {
        let lines = screen.map(Self.unframed).filter { !$0.isEmpty }.suffix(Self.maximumLines)
        let options = Self.options(in: Array(lines))
        let isMenu = options.count >= 2 && options.contains(where: \.isSelected)
        guard isMenu || isWaiting, !lines.isEmpty else { return nil }
        self.lines = Array(lines)
        self.options = isMenu ? options : []
    }

    static func digit(_ number: Int) -> Data {
        Data(String(number).utf8)
    }

    private static func unframed(_ line: String) -> String {
        line.trimmingCharacters(in: frameCharacters)
    }

    private static func options(in lines: [String]) -> [Option] {
        var options: [Option] = []
        for line in lines {
            guard let option = option(in: line) else { continue }
            if option.number == 1 { options = [] }
            guard option.number == options.count + 1 else { continue }
            options.append(option)
        }
        return options
    }

    private static func option(in line: String) -> Option? {
        var rest = Substring(line)
        let isSelected = rest.first.map(selectionMarks.contains) ?? false
        if isSelected { rest = rest.dropFirst().drop(while: \.isWhitespace) }
        let digits = rest.prefix(while: \.isNumber)
        guard (1...2).contains(digits.count), let number = Int(digits) else { return nil }
        rest = rest.dropFirst(digits.count)
        guard let separator = rest.first, separator == "." || separator == ")" else { return nil }
        rest = rest.dropFirst()
        guard rest.first?.isWhitespace == true else { return nil }
        let label = rest.trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty else { return nil }
        return Option(number: number, label: label, isSelected: isSelected)
    }
}

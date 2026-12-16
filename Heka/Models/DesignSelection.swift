import Foundation

struct DesignSelection: Equatable, Sendable {
    struct Style: Equatable, Sendable {
        let name: String
        let value: String
    }

    enum Message: Equatable, Sendable {
        case select(DesignSelection)
        case exit
    }

    static let maximumPayloadBytes = 64_000
    static let maximumHTMLCharacters = 6_000
    static let maximumSelectorCharacters = 400
    static let maximumValueCharacters = 200
    static let curatedStyles = [
        "display", "position", "width", "height", "margin", "padding", "color", "background-color", "font-family", "font-size",
        "font-weight", "line-height", "text-align", "border", "border-radius", "opacity", "flex-direction", "justify-content",
        "align-items", "gap", "overflow", "z-index",
    ]

    let pageURL: String
    let tag: String
    let selector: String
    let html: String
    let isHTMLTruncated: Bool
    let styles: [Style]

    private struct Payload: Decodable {
        var kind: String
        var tag: String?
        var selector: String?
        var html: String?
        var styles: [String: String]?
    }

    enum Failure: LocalizedError, Equatable {
        case tooLarge
        case malformed

        var errorDescription: String? {
            switch self {
            case .tooLarge: String(localized: "The page sent a selection that is too large. Select a smaller element.")
            case .malformed: String(localized: "The page sent a selection Heka couldn’t read.")
            }
        }
    }

    static func decode(_ body: Any, pageURL: URL?) throws -> Message {
        guard let text = body as? String else { throw Failure.malformed }
        guard text.utf8.count <= maximumPayloadBytes else { throw Failure.tooLarge }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(text.utf8)) else { throw Failure.malformed }
        if payload.kind == "exit" { return .exit }
        guard payload.kind == "select", let tag = payload.tag, let selector = payload.selector, let html = payload.html else { throw Failure.malformed }
        let cleanHTML = sanitized(html)
        let tagName = String(sanitized(tag).lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(40))
        guard !tagName.isEmpty else { throw Failure.malformed }
        let styles = curatedStyles.compactMap { name in
            payload.styles?[name].map { Style(name: name, value: String(sanitized($0).prefix(maximumValueCharacters))) }
        }.filter { !$0.value.isEmpty }
        return .select(DesignSelection(pageURL: pageURL?.absoluteString ?? "", tag: tagName,
                                       selector: String(sanitized(selector).split(whereSeparator: \.isNewline).joined(separator: " ").prefix(maximumSelectorCharacters)),
                                       html: String(cleanHTML.prefix(maximumHTMLCharacters)),
                                       isHTMLTruncated: cleanHTML.utf16.count > maximumHTMLCharacters, styles: styles))
    }

    var agentBlock: String {
        var lines = [String(localized: "Element selected in Heka’s browser pane"), "Page: \(pageURL)", "Selector: \(selector)", "Tag: <\(tag)>", ""]
        lines.append(String(localized: "HTML\(isHTMLTruncated ? " (truncated)" : ""):"))
        lines.append(Self.fenced(html, language: "html"))
        if !styles.isEmpty {
            lines.append(String(localized: "Computed styles:"))
            lines.append(Self.fenced(styles.map { "\($0.name): \($0.value);" }.joined(separator: "\n"), language: "css"))
        }
        return lines.joined(separator: "\n")
    }

    private static func fenced(_ text: String, language: String) -> String {
        var longest = 0, run = 0
        for character in text {
            run = character == "`" ? run + 1 : 0
            longest = max(longest, run)
        }
        let fence = String(repeating: "`", count: max(3, longest + 1))
        return "\(fence)\(language)\n\(text)\n\(fence)"
    }

    private static func sanitized(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) })
    }
}

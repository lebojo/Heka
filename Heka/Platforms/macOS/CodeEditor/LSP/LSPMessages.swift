#if os(macOS)
import Foundation

enum LSPMessages {
    static func uri(_ url: URL) -> String { url.standardizedFileURL.absoluteString }

    static func url(fromURI uri: String) -> URL? {
        guard let url = URL(string: uri), url.isFileURL else { return nil }
        return url
    }

    static func initialize(root: URL, processID: Int32) -> RuntimeJSON {
        let rootURI = RuntimeJSON.string(uri(root))
        return [
            "processId": .number(Double(processID)),
            "clientInfo": ["name": "Heka"],
            "rootUri": rootURI,
            "workspaceFolders": [["uri": rootURI, "name": .string(root.lastPathComponent)]],
            "capabilities": [
                "general": ["positionEncodings": ["utf-16"]],
                "window": ["workDoneProgress": true],
                "textDocument": [
                    "synchronization": ["didSave": true],
                    "definition": ["linkSupport": true],
                    "references": [:],
                    "hover": ["contentFormat": ["markdown", "plaintext"]],
                ],
            ],
        ]
    }

    static func didOpen(_ url: URL, languageID: String, version: Int, text: String) -> RuntimeJSON {
        ["textDocument": ["uri": .string(uri(url)), "languageId": .string(languageID), "version": .number(Double(version)), "text": .string(text)]]
    }

    static func didChange(_ url: URL, version: Int, range: LSPRange?, text: String) -> RuntimeJSON {
        var change: [String: RuntimeJSON] = ["text": .string(text)]
        if let range { change["range"] = json(range) }
        return ["textDocument": ["uri": .string(uri(url)), "version": .number(Double(version))], "contentChanges": [.object(change)]]
    }

    static func didSave(_ url: URL) -> RuntimeJSON { identifier(url) }
    static func didClose(_ url: URL) -> RuntimeJSON { identifier(url) }

    static func position(_ url: URL, _ position: LSPPosition, includingDeclaration: Bool? = nil) -> RuntimeJSON {
        var params: [String: RuntimeJSON] = ["textDocument": ["uri": .string(uri(url))], "position": json(position)]
        if let includingDeclaration { params["context"] = ["includeDeclaration": .bool(includingDeclaration)] }
        return .object(params)
    }

    static func syncKind(from initializeResult: RuntimeJSON) -> Int? {
        guard let sync = initializeResult["capabilities"]?["textDocumentSync"] else { return nil }
        return sync.int ?? sync["change"]?.int
    }

    static func locations(from result: RuntimeJSON) -> [LSPLocation] {
        let items: [RuntimeJSON]
        switch result {
        case .array(let array): items = array
        case .object: items = [result]
        default: return []
        }
        return items.compactMap { item in
            let uri = item["targetUri"]?.string ?? item["uri"]?.string
            let range = item["targetSelectionRange"] ?? item["range"]
            guard let uri, let url = url(fromURI: uri), let range = self.range(from: range) else { return nil }
            return LSPLocation(url: url, range: range)
        }
    }

    static func hover(from result: RuntimeJSON) -> String? {
        guard let contents = result["contents"] else { return nil }
        let parts = (contents.array ?? [contents]).compactMap(markup)
        let text = parts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    enum Progress: Equatable {
        case began(String?)
        case ended
    }

    static func progress(from params: RuntimeJSON) -> Progress? {
        guard let value = params["value"], let kind = value["kind"]?.string else { return nil }
        switch kind {
        case "begin": return .began(value["title"]?.string)
        case "end": return .ended
        default: return nil
        }
    }

    private static func markup(_ value: RuntimeJSON) -> String? {
        if let string = value.string { return string }
        guard let text = value["value"]?.string else { return nil }
        if let language = value["language"]?.string { return "```\(language)\n\(text)\n```" }
        return text
    }

    private static func identifier(_ url: URL) -> RuntimeJSON {
        ["textDocument": ["uri": .string(uri(url))]]
    }

    private static func json(_ position: LSPPosition) -> RuntimeJSON {
        ["line": .number(Double(position.line)), "character": .number(Double(position.character))]
    }

    private static func json(_ range: LSPRange) -> RuntimeJSON {
        ["start": json(range.start), "end": json(range.end)]
    }

    private static func range(from value: RuntimeJSON?) -> LSPRange? {
        guard let start = position(from: value?["start"]), let end = position(from: value?["end"]) else { return nil }
        return LSPRange(start: start, end: end)
    }

    private static func position(from value: RuntimeJSON?) -> LSPPosition? {
        guard let line = value?["line"]?.int, let character = value?["character"]?.int else { return nil }
        return LSPPosition(line: line, character: character)
    }
}
#endif

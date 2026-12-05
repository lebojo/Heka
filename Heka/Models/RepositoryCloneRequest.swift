import Foundation

struct RepositoryCloneRequest: Equatable, Sendable {
    private static let schemes: Set<String> = ["https", "http", "ssh", "git", "file", "git+ssh", "ssh+git"]

    let source: String
    let parent: URL
    let name: String

    var destination: URL { parent.appendingPathComponent(name, isDirectory: true) }

    var gitSource: String { Self.isLocalPath(source) ? (source as NSString).expandingTildeInPath : source }

    init(source: String, parent: URL, name: String) {
        self.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        self.parent = parent.standardizedFileURL
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func validate() throws(RepositoryCloneFailure) {
        guard Self.isValidSource(source) else { throw .invalidSource }
        guard Self.isValidName(name) else { throw .invalidName }
    }

    static func isValidSource(_ source: String) -> Bool {
        let source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty, !source.hasPrefix("-"), !source.contains(where: \.isNewline) else { return false }
        if isLocalPath(source) { return true }
        guard !source.contains(where: \.isWhitespace) else { return false }
        if let separator = source.range(of: "://") {
            let scheme = source[..<separator.lowerBound].lowercased()
            return schemes.contains(scheme) && separator.upperBound < source.endIndex
        }
        guard let match = source.wholeMatch(of: #/(?:[^@/\s]+@)?([^/:\s]+):\S+/#) else { return false }
        return !schemes.contains(match.output.1.lowercased())
    }

    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0") && !name.hasPrefix("-")
    }

    static func suggestedName(for source: String) -> String {
        var text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/.git") { text.removeLast(5) }
        while text.hasSuffix("/") { text.removeLast() }
        let path: Substring
        if let separator = text.range(of: "://") {
            let location = text[separator.upperBound...]
            path = location.contains("/") ? location : location.split(separator: "@").last?.split(separator: ":").first ?? ""
        } else {
            path = Substring(text)
        }
        var name = String(path.split(whereSeparator: { $0 == "/" || $0 == ":" }).last ?? "")
        for suffix in [".git", ".bundle"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        return isValidName(name) ? name : ""
    }

    static func defaultParent(remembered: String, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                              environmentHome: URL? = nil) -> URL {
        if let environmentHome {
            return [environmentHome.appendingPathComponent("Developer", isDirectory: true)].first(where: WorkspacePath.isFolder) ?? environmentHome
        }
        let candidates = [remembered.isEmpty ? nil : URL(fileURLWithPath: remembered), home.appendingPathComponent("Developer")]
        return candidates.compactMap(\.self).first(where: WorkspacePath.isFolder) ?? home
    }

    private static func isLocalPath(_ source: String) -> Bool {
        source.hasPrefix("/") || source.hasPrefix("~")
    }
}

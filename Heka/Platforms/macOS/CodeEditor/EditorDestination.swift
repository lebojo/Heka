#if os(macOS)
import Foundation

struct EditorDestination: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let line: Int
    let column: Int
    let isReadOnly: Bool
}

struct EditorNavigation {
    let canGoBack: Bool
    let open: (EditorDestination, EditorDestination) -> Void
    let back: () -> Void
}

struct ReferenceRow: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let displayPath: String
    let line: Int
    let column: Int
    let snippet: String
    let isReadOnly: Bool

    static let locationLimit = 200
    static let fileLimit = 40

    @concurrent static func rows(for locations: [LSPLocation], root: URL, source: any InspectorSource) async -> (rows: [ReferenceRow], omitted: Int) {
        let shown = Array(locations.prefix(locationLimit))
        var files: [URL: [Substring]] = [:]
        for url in Set(shown.map(\.url)).sorted(by: { $0.path < $1.path }).prefix(fileLimit) {
            guard let content = try? await source.editableTextContent(url) else { continue }
            files[url] = content.text.split(separator: "\n", omittingEmptySubsequences: false)
        }
        let resolvedRoot = root.resolvingSymlinksInPath().path
        let prefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        let rows = shown.map { location -> ReferenceRow in
            let path = location.url.resolvingSymlinksInPath().path
            let inside = path.hasPrefix(prefix)
            let lines = files[location.url]
            let text = lines.flatMap { $0.indices.contains(location.range.start.line) ? $0[location.range.start.line] : nil }
            return ReferenceRow(url: location.url, displayPath: inside ? String(path.dropFirst(prefix.count)) : location.url.path,
                                line: location.range.start.line + 1, column: location.range.start.character + 1,
                                snippet: text.map { String($0.trimmingCharacters(in: .whitespaces).prefix(200)) } ?? "", isReadOnly: !inside)
        }
        return (rows.sorted { ($0.displayPath, $0.line) < ($1.displayPath, $1.line) }, locations.count - shown.count)
    }
}
#endif

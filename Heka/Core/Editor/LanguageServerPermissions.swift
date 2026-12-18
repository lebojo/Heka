import Foundation

nonisolated struct LanguageServerPermissions: Codable, Equatable, Sendable {
    private(set) var projects: Set<String> = []

    var isEmpty: Bool { projects.isEmpty }

    static func key(for root: URL) -> String {
        root.resolvingSymlinksInPath().standardizedFileURL.path
    }

    func allows(_ root: URL) -> Bool {
        projects.contains(Self.key(for: root))
    }

    mutating func allow(_ root: URL) {
        projects.insert(Self.key(for: root))
    }

    mutating func revokeAll() {
        projects.removeAll()
    }
}

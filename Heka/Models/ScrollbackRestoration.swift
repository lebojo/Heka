import Foundation

nonisolated struct ScrollbackRestoration: Codable, Equatable, Sendable {
    static let lineChoices = [500, 1000, 2000, 5000]
    static let disabled = ScrollbackRestoration(isEnabled: false)

    var isEnabled = true
    var lines = 2000

    var keptLines: Int { min(max(lines, 500), 5000) }
}

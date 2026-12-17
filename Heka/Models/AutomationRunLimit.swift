import Foundation

nonisolated struct AutomationRunLimit: Codable, Equatable, Sendable {
    static let range = 1...10

    var maximum = 3
    var countsWaitingRuns = true

    var slots: Int { min(max(maximum, Self.range.lowerBound), Self.range.upperBound) }

    func isFull(working: Int, waiting: Int, queued: Int = 0) -> Bool {
        working + (countsWaitingRuns ? waiting : 0) + queued >= slots
    }
}

import Foundation

struct AppUpdateVersion: Comparable, Sendable, CustomStringConvertible {
    let components: [Int]
    let prerelease: String?

    init?(_ text: String) {
        let trimmed = text.hasPrefix("v") ? text.dropFirst() : Substring(text)
        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let base = parts.first, !base.isEmpty else { return nil }
        let numbers = base.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard numbers.allSatisfy({ $0 != nil }) else { return nil }
        components = numbers.compactMap { $0 }
        prerelease = parts.count > 1 ? String(parts[1]) : nil
    }

    var description: String {
        let base = components.map(String.init).joined(separator: ".")
        return prerelease.map { "\(base)-\($0)" } ?? base
    }

    static func == (lhs: AppUpdateVersion, rhs: AppUpdateVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    static func < (lhs: AppUpdateVersion, rhs: AppUpdateVersion) -> Bool {
        for index in 0..<max(lhs.components.count, rhs.components.count) where lhs.component(at: index) != rhs.component(at: index) {
            return lhs.component(at: index) < rhs.component(at: index)
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case let (left?, right?): return left.compare(right, options: .numeric) == .orderedAscending
        case (.some, .none): return true
        default: return false
        }
    }

    private func component(at index: Int) -> Int {
        components.indices.contains(index) ? components[index] : 0
    }
}

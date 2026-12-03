import Foundation

enum OnboardingLaunch: Equatable, Sendable {
    case none
    case complete
    case present(OnboardingStep)

    init(isCompleted: Bool, completedRelease: String, currentRelease: String, isWorkspaceEmpty: Bool) {
        if !isCompleted {
            self = isWorkspaceEmpty ? .present(.welcome) : .complete
        } else if !currentRelease.isEmpty && completedRelease != currentRelease {
            self = .present(.setup)
        } else {
            self = .none
        }
    }

    static var currentRelease: String {
        release(of: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }

    static func updateReminder(pending: [String], acknowledged: String) -> String? {
        let skipped = Set(acknowledged.components(separatedBy: ", "))
        guard !pending.isEmpty, !Set(pending).isSubset(of: skipped) else { return nil }
        return pending.sorted().joined(separator: ", ")
    }

    static func remindsUpdates(isCompleted: Bool, presented: OnboardingStep?, wasDismissed: Bool) -> Bool {
        guard isCompleted else { return false }
        return presented == .setup || presented == nil && !wasDismissed
    }

    static func release(of version: String) -> String {
        let components = version.split(separator: "-").first.map { $0.split(separator: ".").map(String.init) } ?? []
        guard let major = components.first.flatMap(Int.init) else { return "" }
        let minor = components.dropFirst().first.flatMap(Int.init) ?? 0
        return "\(major).\(minor)"
    }
}

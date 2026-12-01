import Foundation

@MainActor protocol AppUpdateNotifying {
    func notify(_ release: AppUpdateRelease, currentVersion: String) async -> Bool
}

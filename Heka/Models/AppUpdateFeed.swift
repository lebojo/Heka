import Foundation

protocol AppUpdateFeed: Sendable {
    func latestRelease() async throws -> AppUpdateRelease
}

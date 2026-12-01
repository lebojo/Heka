import Foundation

enum AppUpdateCheck: Equatable, Sendable {
    case upToDate
    case available(AppUpdateRelease)
    case failed(String)
}

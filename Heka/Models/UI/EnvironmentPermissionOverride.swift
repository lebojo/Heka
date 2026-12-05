import Foundation

enum EnvironmentPermissionOverride: String, CaseIterable, Identifiable, Sendable {
    case followSettings, ask, skip

    init(_ skipsPermissions: Bool?) {
        switch skipsPermissions {
        case nil: self = .followSettings
        case false?: self = .ask
        case true?: self = .skip
        }
    }

    var id: Self { self }

    var skipsPermissions: Bool? {
        switch self {
        case .followSettings: nil
        case .ask: false
        case .skip: true
        }
    }

    var title: String {
        switch self {
        case .followSettings: String(localized: "Follow Settings")
        case .ask: String(localized: "Ask for Permission")
        case .skip: String(localized: "Don’t Ask")
        }
    }
}

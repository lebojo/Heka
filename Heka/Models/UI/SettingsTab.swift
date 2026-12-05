import Foundation

enum SettingsTab: String, CaseIterable, Sendable {
    case general, display, agents, environments, prompts, shortcuts, mobileControl

    static let storageKey = "settings.tab"
}

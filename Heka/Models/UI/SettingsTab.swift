import Foundation

enum SettingsTab: String, CaseIterable, Sendable {
    case general, display, agents, environments, prompts, tasks, shortcuts, dictation, mobileControl

    static let storageKey = "settings.tab"

    var title: LocalizedStringResource {
        switch self {
        case .general: "General"
        case .display: "Display"
        case .agents: "Agents"
        case .environments: "Workspaces"
        case .prompts: "Prompts"
        case .tasks: "Tasks"
        case .shortcuts: "Shortcuts"
        case .dictation: "Dictation"
        case .mobileControl: "Mobile Control"
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .display: "rectangle.split.2x1"
        case .agents: "sparkles"
        case .environments: "square.stack"
        case .prompts: "text.bubble"
        case .tasks: "checklist"
        case .shortcuts: "keyboard"
        case .dictation: "mic"
        case .mobileControl: "iphone"
        }
    }
}

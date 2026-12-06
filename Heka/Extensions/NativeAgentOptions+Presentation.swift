import Foundation

extension NativeAgentOptions {
    var modelTitle: String { currentModel?.name ?? AgentModel.automatic.title }

    var effortTitle: String { shownEffort.map(Self.title(ofEffort:)) ?? AgentEffort.automatic.title }

    var modeTitle: String { currentMode?.name ?? String(localized: "Mode", comment: "Menu that picks the agent's mode in the chat composer") }

    static func title(ofEffort effort: String) -> String {
        if let known = AgentEffort(rawValue: effort), known != .automatic { return known.title }
        switch effort {
        case "default", "auto": return AgentEffort.automatic.title
        case "none": return String(localized: "None", comment: "Reasoning effort level that turns reasoning off")
        case "minimal": return String(localized: "Minimal", comment: "Reasoning effort level, the lowest one that still reasons")
        case "ultra": return String(localized: "Ultra", comment: "Reasoning effort level above Max")
        default: return effort.prefix(1).uppercased() + effort.dropFirst()
        }
    }
}

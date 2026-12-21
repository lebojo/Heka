import Foundation

enum ClaudeRuntimeOptions {
    static let defaultModel = "default"

    static func models(in initialize: RuntimeJSON?) -> [NativeAgentModel] {
        (initialize?["models"]?.array ?? []).compactMap { model in
            guard let id = model["value"]?.string, !id.isEmpty else { return nil }
            let efforts = model["supportsEffort"]?.bool == false ? [] : (model["supportedEffortLevels"]?.array ?? []).compactMap(\.string)
            return NativeAgentModel(id: id, name: model["displayName"]?.string ?? id, efforts: efforts, isDefault: id == defaultModel)
        }
    }

    static func commands(in initialize: RuntimeJSON?) -> [NativeAgentCommand] {
        (initialize?["commands"]?.array ?? []).compactMap { command in
            guard let name = command["name"]?.string, !name.isEmpty, !name.hasPrefix("_"), !hiddenCommands.contains(name) else { return nil }
            let hint = command["argumentHint"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
            return NativeAgentCommand(name: name, summary: command["description"]?.string ?? "", argument: hint.isEmpty ? nil : hint)
        }
    }

    static let bypassMode = "bypassPermissions"

    static func modes(allowingBypass: Bool) -> [NativeAgentMode] {
        [NativeAgentMode(id: "default", name: String(localized: "Ask", comment: "Claude Code mode that asks before editing files or running commands"),
                         summary: String(localized: "Asks before editing files or running commands.", comment: "Description of the Ask mode"),
                         systemImage: "hand.raised"),
         NativeAgentMode(id: "acceptEdits", name: String(localized: "Accept Edits", comment: "Claude Code mode that edits files without asking"),
                         summary: String(localized: "Edits files without asking, still asks before commands.", comment: "Description of the Accept Edits mode"),
                         systemImage: "square.and.pencil"),
         NativeAgentMode(id: "plan", name: String(localized: "Plan", comment: "Agent mode that proposes a plan without editing"),
                         summary: String(localized: "Explores and proposes a plan, without editing anything.", comment: "Description of the Plan mode"),
                         systemImage: "list.bullet.clipboard"),
         NativeAgentMode(id: bypassMode, name: String(localized: "Bypass Permissions", comment: "Claude Code mode that never asks for permission"),
                         summary: String(localized: "Never asks. Only for a safe environment.", comment: "Description of the Bypass Permissions mode"),
                         systemImage: "exclamationmark.shield")]
            .filter { allowingBypass || $0.id != bypassMode }
    }

    static func mode(in initialize: RuntimeJSON?) -> String? {
        initialize?["current_permission_mode"]?.string.map(normalized)
    }

    static func normalized(_ mode: String) -> String {
        mode == "manual" ? "default" : mode
    }

    static func options(models: [NativeAgentModel], commands: [NativeAgentCommand], chosen: String?, settings: RuntimeJSON?,
                        mode: String? = nil, allowsBypass: Bool = false) -> NativeAgentOptions {
        let effective = settings?["effective"]?["model"]?.string
        let known = Set(models.map(\.id))
        let model = chosen ?? effective.flatMap { known.contains($0) ? $0 : nil } ?? (known.contains(defaultModel) ? defaultModel : effective)
        let effort = settings?["applied"]?["effort"]?.string
        return NativeAgentOptions(models: models, model: model, effort: effort, commands: commands, modes: modes(allowingBypass: allowsBypass), mode: mode)
    }

    static func versionOnLatestChannel(_ version: String?, settings: RuntimeJSON?) -> String? {
        settings?["effective"]?["autoUpdatesChannel"]?.string == "stable" ? nil : version
    }

    private static let hiddenCommands: Set<String> = ["model", "effort", "config", "fast", "color", "heapdump"]
}

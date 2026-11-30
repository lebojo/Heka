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

    static func options(models: [NativeAgentModel], commands: [NativeAgentCommand], chosen: String?, settings: RuntimeJSON?) -> NativeAgentOptions {
        let effective = settings?["effective"]?["model"]?.string
        let known = Set(models.map(\.id))
        let model = chosen ?? effective.flatMap { known.contains($0) ? $0 : nil } ?? (known.contains(defaultModel) ? defaultModel : effective)
        let effort = settings?["applied"]?["effort"]?.string
        return NativeAgentOptions(models: models, model: model, effort: effort, commands: commands)
    }

    private static let hiddenCommands: Set<String> = ["model", "effort", "config", "fast", "color", "heapdump"]
}

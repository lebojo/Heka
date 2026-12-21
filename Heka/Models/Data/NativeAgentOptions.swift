import Foundation

struct NativeAgentModel: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    var efforts: [String] = []
    var defaultEffort: String?
    var isDefault = false
}

struct NativeAgentMode: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    var summary = ""
    var systemImage = "slider.horizontal.3"
}

struct NativeAgentCommand: Codable, Hashable, Sendable {
    let name: String
    var summary: String
    var argument: String?
    var opensPanel = false
}

struct NativeAgentOptions: Codable, Hashable, Sendable {
    var models: [NativeAgentModel] = []
    var model: String?
    var effort: String?
    var commands: [NativeAgentCommand] = []
    var modes: [NativeAgentMode] = []
    var mode: String?
    var version: String?

    var hasChoices: Bool { !models.isEmpty }

    var currentModel: NativeAgentModel? {
        guard let model else { return models.first(where: \.isDefault) }
        return models.first { $0.id == model } ?? NativeAgentModel(id: model, name: model, efforts: effort.map { [$0] } ?? [])
    }

    var choices: [NativeAgentModel] {
        guard let currentModel, !models.contains(where: { $0.id == currentModel.id }) else { return models }
        return [currentModel] + models
    }

    var efforts: [String] { currentModel?.efforts ?? [] }

    var shownEffort: String? { effort ?? currentModel?.defaultEffort }

    var currentMode: NativeAgentMode? {
        guard let mode else { return nil }
        return modes.first { $0.id == mode } ?? NativeAgentMode(id: mode, name: mode)
    }

    var modeChoices: [NativeAgentMode] {
        guard let currentMode, !modes.contains(where: { $0.id == currentMode.id }) else { return modes }
        return [currentMode] + modes
    }

    func selecting(model id: String) -> NativeAgentOptions {
        var options = self
        options.model = id
        if let effort, !options.efforts.contains(effort) { options.effort = options.currentModel?.defaultEffort }
        return options
    }

    func selecting(effort: String) -> NativeAgentOptions {
        var options = self
        options.effort = effort
        return options
    }

    func selecting(mode id: String) -> NativeAgentOptions {
        var options = self
        options.mode = id
        return options
    }
}

extension NativeAgentOptions {
    private enum CodingKeys: String, CodingKey { case models, model, effort, commands, modes, mode, version }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        models = try container.decodeIfPresent([NativeAgentModel].self, forKey: .models) ?? []
        model = try container.decodeIfPresent(String.self, forKey: .model)
        effort = try container.decodeIfPresent(String.self, forKey: .effort)
        commands = try container.decodeIfPresent([NativeAgentCommand].self, forKey: .commands) ?? []
        modes = try container.decodeIfPresent([NativeAgentMode].self, forKey: .modes) ?? []
        mode = try container.decodeIfPresent(String.self, forKey: .mode)
        version = try container.decodeIfPresent(String.self, forKey: .version)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(models, forKey: .models)
        try container.encodeIfPresent(model, forKey: .model)
        try container.encodeIfPresent(effort, forKey: .effort)
        try container.encode(commands, forKey: .commands)
        if !modes.isEmpty { try container.encode(modes, forKey: .modes) }
        try container.encodeIfPresent(mode, forKey: .mode)
        try container.encodeIfPresent(version, forKey: .version)
    }
}

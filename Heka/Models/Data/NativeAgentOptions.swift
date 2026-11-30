import Foundation

struct NativeAgentModel: Codable, Hashable, Identifiable, Sendable {
    let id: String
    var name: String
    var efforts: [String] = []
    var defaultEffort: String?
    var isDefault = false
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
}

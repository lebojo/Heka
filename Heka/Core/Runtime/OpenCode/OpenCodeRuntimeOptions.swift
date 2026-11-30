import Foundation

struct OpenCodeRuntimeCatalog: Equatable, Sendable {
    var commands: Set<String> = []
    var skills: [String: String] = [:]

    func claims(_ name: String) -> Bool {
        commands.contains(name) || skills[name] != nil
    }
}

enum OpenCodeRuntimeOptions {
    static let defaultVariant = "default"

    static func identifier(of reference: RuntimeJSON?) -> String? {
        guard let provider = reference?["providerID"]?.string, let model = reference?["id"]?.string ?? reference?["modelID"]?.string,
              !provider.isEmpty, !model.isEmpty else { return nil }
        return provider + "/" + model
    }

    static func variant(of reference: RuntimeJSON?) -> String? {
        guard let variant = reference?["variant"]?.string, variant != defaultVariant, !variant.isEmpty else { return nil }
        return variant
    }

    static func models(in list: RuntimeJSON, default fallback: RuntimeJSON?) -> [NativeAgentModel] {
        let defaultID = identifier(of: fallback)
        var seen = Set<String>()
        return (list["data"]?.array ?? []).compactMap { model in
            guard model["enabled"]?.bool != false, model["status"]?.string != "deprecated", let id = identifier(of: model),
                  seen.insert(id).inserted else { return nil }
            let efforts = (model["variants"]?.array ?? []).compactMap { $0["id"]?.string }.filter { $0 != defaultVariant }
            return NativeAgentModel(id: id, name: model["name"]?.string ?? id, efforts: efforts, isDefault: id == defaultID)
        }
    }

    static func commands(_ commands: RuntimeJSON?, skills: RuntimeJSON?) -> ([NativeAgentCommand], OpenCodeRuntimeCatalog) {
        var catalog = OpenCodeRuntimeCatalog()
        var listed: [NativeAgentCommand] = []
        for command in commands?["data"]?.array ?? [] {
            guard let name = command["name"]?.string, isCommandName(name), catalog.commands.insert(name).inserted else { continue }
            listed.append(NativeAgentCommand(name: name, summary: command["description"]?.string ?? ""))
        }
        for skill in skills?["data"]?.array ?? [] {
            guard let name = skill["name"]?.string, isCommandName(name), let id = skill["id"]?.string, !catalog.commands.contains(name),
                  catalog.skills[name] == nil else { continue }
            catalog.skills[name] = id
            listed.append(NativeAgentCommand(name: name, summary: skill["description"]?.string ?? ""))
        }
        listed += OpenCodeRuntimePanel.builtinCommands(excluding: Set(listed.map(\.name)))
        return (listed, catalog)
    }

    private static func isCommandName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains(where: \.isWhitespace)
    }

    static func reference(for model: String, variant: String?) -> RuntimeJSON? {
        guard var reference = OpenCodeRuntime.model(model)?.object else { return nil }
        if let variant { reference["variant"] = .string(variant) }
        return .object(reference)
    }
}

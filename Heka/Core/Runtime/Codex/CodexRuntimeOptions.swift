import Foundation

struct CodexRuntimeSkill: Equatable, Sendable {
    let name: String
    let path: String
    let summary: String
}

enum CodexRuntimeOptions {
    static func models(in page: RuntimeJSON) -> [NativeAgentModel] {
        (page["data"]?.array ?? []).compactMap { model in
            guard model["hidden"]?.bool != true, let id = model["model"]?.string ?? model["id"]?.string else { return nil }
            let efforts = (model["supportedReasoningEfforts"]?.array ?? []).compactMap { $0["reasoningEffort"]?.string }
            return NativeAgentModel(id: id, name: model["displayName"]?.string ?? id, efforts: efforts,
                                    defaultEffort: model["defaultReasoningEffort"]?.string, isDefault: model["isDefault"]?.bool == true)
        }
    }

    static func modes(current: CodexRuntimePermissions) -> [NativeAgentMode] {
        CodexRuntimePermissions.allCases.filter { $0 != .fullAccess || current == .fullAccess }.map {
            NativeAgentMode(id: $0.rawValue, name: $0.title, summary: $0.summary, systemImage: $0.systemImage)
        }
    }

    static func skills(in list: RuntimeJSON) -> [CodexRuntimeSkill] {
        var names = Set<String>()
        return (list["data"]?.array ?? []).flatMap { $0["skills"]?.array ?? [] }.compactMap { skill in
            guard skill["enabled"]?.bool != false, let name = skill["name"]?.string, let path = skill["path"]?.string,
                  names.insert(name).inserted else { return nil }
            let summary = skill["interface"]?["shortDescription"]?.string ?? skill["shortDescription"]?.string ?? skill["description"]?.string ?? ""
            return CodexRuntimeSkill(name: name, path: path, summary: summary)
        }
    }

    static func input(for text: String, skills: [CodexRuntimeSkill]) -> RuntimeJSON {
        guard let invocation = RuntimeSlashInvocation(text), let skill = skills.first(where: { $0.name == invocation.name }) else {
            return [["type": "text", "text": .string(text), "text_elements": []]]
        }
        let mention = "$" + skill.name + (invocation.arguments.isEmpty ? "" : " " + invocation.arguments)
        return [["type": "text", "text": .string(mention), "text_elements": []],
                ["type": "skill", "name": .string(skill.name), "path": .string(skill.path)]]
    }
}

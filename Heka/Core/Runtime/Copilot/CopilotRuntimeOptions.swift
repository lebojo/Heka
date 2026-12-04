import Foundation

enum CopilotRuntimeCommandOutcome: Equatable, Sendable {
    case prompt(String)
    case result(String)
    case modelChanged
    case unsupported
}

enum CopilotRuntimeOptions {
    static let automaticModel = "auto"

    static func models(in list: RuntimeJSON) -> [NativeAgentModel] {
        (list["models"]?.array ?? []).compactMap { model in
            guard let id = model["id"]?.string, model["policy"]?["state"]?.string != "disabled" else { return nil }
            let efforts = model["supportedReasoningEfforts"]?.array?.compactMap(\.string)
                ?? model["capabilities"]?["supports"]?["reasoning_effort"]?.array?.compactMap(\.string) ?? []
            return NativeAgentModel(id: id, name: model["name"]?.string ?? id, efforts: efforts,
                                    defaultEffort: model["defaultReasoningEffort"]?.string, isDefault: id == automaticModel)
        }
    }

    static var modes: [NativeAgentMode] {
        [NativeAgentMode(id: "interactive", name: String(localized: "Interactive", comment: "Copilot mode where the agent works with you"),
                         summary: String(localized: "Works with you and waits for your answers.", comment: "Description of the Interactive mode"),
                         systemImage: "bubble.left.and.bubble.right"),
         NativeAgentMode(id: "plan", name: String(localized: "Plan", comment: "Agent mode that proposes a plan without editing"),
                         summary: String(localized: "Explores and proposes a plan, without editing anything.", comment: "Description of the Plan mode"),
                         systemImage: "list.bullet.clipboard"),
         NativeAgentMode(id: "autopilot", name: String(localized: "Autopilot", comment: "Copilot mode where the agent works on its own"),
                         summary: String(localized: "Works on its own until the task is done.", comment: "Description of the Autopilot mode"),
                         systemImage: "airplane")]
    }

    static func commands(in list: RuntimeJSON) -> [NativeAgentCommand] {
        (list["commands"]?.array ?? []).compactMap { command in
            guard let name = command["name"]?.string, command["experimental"]?.bool != true, !hiddenCommands.contains(name) else { return nil }
            let hint = command["input"]?["hint"]?.string
            return NativeAgentCommand(name: name, summary: command["description"]?.string ?? "", argument: hint)
        }
    }

    static func adopt(current: RuntimeJSON?, into options: inout NativeAgentOptions) {
        guard let current else { return }
        options.model = current["modelId"]?.string ?? options.model ?? (options.models.contains { $0.id == automaticModel } ? automaticModel : nil)
        if let effort = current["reasoningEffort"]?.string { options.effort = effort }
    }

    static func adopt(modelChange data: RuntimeJSON, into options: inout NativeAgentOptions) -> Bool {
        let before = options
        if let model = data["newModel"]?.string, data["source"]?.string != "automatic" { options.model = model }
        if let effort = data["reasoningEffort"]?.string { options.effort = effort }
        return options != before
    }

    static func outcome(of result: RuntimeJSON) -> CopilotRuntimeCommandOutcome {
        switch result["kind"]?.string {
        case "agent-prompt":
            guard let prompt = result["prompt"]?.string, !prompt.isEmpty else { return .unsupported }
            return .prompt(prompt)
        case "text":
            return .result(result["text"]?.string ?? "")
        case "completed":
            return .result(result["message"]?.string ?? "")
        case "set-model":
            return .modelChanged
        default:
            return .unsupported
        }
    }

    private static let hiddenCommands: Set<String> = ["model", "remote", "sandbox", "subconscious", "index", "allow-all", "permissions",
                                                      "reset-allowed-tools", "autopilot"]
}

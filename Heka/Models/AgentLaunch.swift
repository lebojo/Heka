import Foundation

struct AgentChoice: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
}

struct AgentLaunch: Codable, Hashable, Sendable {
    enum Trigger: Sendable {
        case newTerminal, newWorktree
    }

    var agent: ConversationAgent = .claude
    var generic: AgentDefinition?
    var onNewWorktree = false
    var onNewTerminal = false
    var skipsPermissions = false
    var nativeAgents: Set<ConversationAgent> = []

    var previewCommand: String {
        ShellWords.line(generic?.command ?? agent.launchCommand(skippingPermissions: skipsPermissions), expandingHome: true)
    }

    var title: String { generic?.name ?? agent.title }

    var terminalAgent: TerminalAgent { generic.map { .generic($0.reference) } ?? .integrated(agent) }

    var integratedAgent: ConversationAgent? { generic == nil ? agent : nil }

    var choiceID: String { generic?.id ?? agent.rawValue }

    mutating func choose(_ id: String, among definitions: [AgentDefinition]) {
        if let integrated = ConversationAgent(rawValue: id) {
            agent = integrated
            generic = nil
        } else if let definition = definitions.first(where: { $0.id == id && $0.acceptsPrompt }) {
            generic = definition
        }
    }

    func choices(among deep: [ConversationAgent], generic definitions: [AgentDefinition]) -> [AgentChoice] {
        var choices = deep.map { AgentChoice(id: $0.rawValue, title: $0.title) }
            + definitions.filter(\.acceptsPrompt).map { AgentChoice(id: $0.id, title: $0.name) }
        if !choices.contains(where: { $0.id == choiceID }) { choices.insert(AgentChoice(id: choiceID, title: title), at: 0) }
        return choices
    }

    func draftingAgent(among installed: [ConversationAgent]) -> ConversationAgent {
        guard generic != nil, !installed.isEmpty, !installed.contains(agent) else { return agent }
        return installed[0]
    }

    func running(_ running: TerminalAgent?, custom: [AgentDefinition] = []) -> AgentLaunch {
        var launch = self
        switch running {
        case .integrated(let agent):
            launch.agent = agent
            launch.generic = nil
        case .generic(let agent):
            if let definition = AgentCatalog.definition(id: agent.id) ?? custom.first(where: { $0.id == agent.id }), definition.acceptsPrompt { launch.generic = definition }
        case nil: break
        }
        return launch
    }

    func command(prompt: String) -> [String] {
        guard let generic else { return agent.promptCommand(prompt, skippingPermissions: skipsPermissions) }
        return generic.promptCommand(prompt) ?? generic.launchCommand
    }

    func usesNativeRuntime(for agent: ConversationAgent) -> Bool {
        nativeAgents.contains(agent)
    }

    subscript(nativeRuntime agent: ConversationAgent) -> Bool {
        get { nativeAgents.contains(agent) }
        set { if newValue { nativeAgents.insert(agent) } else { nativeAgents.remove(agent) } }
    }

    func launches(on trigger: Trigger) -> Bool {
        switch trigger {
        case .newTerminal: onNewTerminal
        case .newWorktree: onNewWorktree
        }
    }

    func command(on trigger: Trigger) -> [String] {
        guard launches(on: trigger) else { return [] }
        return generic?.launchCommand ?? agent.launchCommand(skippingPermissions: skipsPermissions)
    }
}

extension AgentLaunch {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let agent = try? container.decodeIfPresent(ConversationAgent.self, forKey: .agent) { self.agent = agent }
        if let onNewWorktree = try? container.decodeIfPresent(Bool.self, forKey: .onNewWorktree) { self.onNewWorktree = onNewWorktree }
        if let onNewTerminal = try? container.decodeIfPresent(Bool.self, forKey: .onNewTerminal) { self.onNewTerminal = onNewTerminal }
        generic = (try? container.decodeIfPresent(AgentDefinition.self, forKey: .generic)).flatMap(AgentDefinition.restored)
        if let skipsPermissions = try? container.decodeIfPresent(Bool.self, forKey: .skipsPermissions) { self.skipsPermissions = skipsPermissions }
        if let nativeAgents = try? container.decodeIfPresent(Set<ConversationAgent>.self, forKey: .nativeAgents) { self.nativeAgents = nativeAgents }
    }
}

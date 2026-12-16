import Foundation

struct GenericAgent: Codable, Hashable, Identifiable, Sendable {
    static let maximumIDLength = 128
    static let maximumNameLength = 64

    let id: String
    let name: String

    init(id: String, name: String) {
        self.id = String(id.prefix(Self.maximumIDLength))
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmed.isEmpty ? self.id : String(trimmed.prefix(Self.maximumNameLength))
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        self.init(id: id, name: (try? container.decodeIfPresent(String.self, forKey: .name)) ?? id)
    }

    var monogram: String {
        let words = name.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard let first = words.first else { return "?" }
        let second = words.dropFirst().first?.first.map(String.init) ?? String(first.dropFirst().prefix(1)).lowercased()
        return first.prefix(1).uppercased() + second
    }

    var colorIndex: Int {
        Int(id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 } % UInt32(Int32.max))
    }
}

enum TerminalAgent: Hashable, Identifiable, Sendable {
    case integrated(ConversationAgent)
    case generic(GenericAgent)

    static let claude = TerminalAgent.integrated(.claude)
    static let codex = TerminalAgent.integrated(.codex)
    static let copilot = TerminalAgent.integrated(.copilot)
    static let openCode = TerminalAgent.integrated(.openCode)

    init(id: String, name: String? = nil) {
        if let integrated = ConversationAgent(rawValue: id) {
            self = .integrated(integrated)
        } else {
            self = .generic(GenericAgent(id: id, name: name ?? AgentCatalog.definition(id: id)?.name ?? id))
        }
    }

    var id: String {
        switch self {
        case .integrated(let agent): agent.rawValue
        case .generic(let agent): agent.id
        }
    }

    var title: String {
        switch self {
        case .integrated(let agent): agent.title
        case .generic(let agent): agent.name
        }
    }

    var integrated: ConversationAgent? {
        if case .integrated(let agent) = self { return agent }
        return nil
    }

    var generic: GenericAgent? {
        if case .generic(let agent) = self { return agent }
        return nil
    }
}

extension TerminalAgent: Codable {
    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let id = try? container.decode(String.self) {
            self.init(id: id)
        } else {
            let agent = try container.decode(GenericAgent.self)
            self.init(id: agent.id, name: agent.name)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .integrated(let agent): try container.encode(agent.rawValue)
        case .generic(let agent):
            if AgentCatalog.definition(id: agent.id)?.name == agent.name { try container.encode(agent.id) } else { try container.encode(agent) }
        }
    }
}

import Foundation

struct TerminalSummary: Codable, Equatable, Sendable {
    var agent: TerminalAgent?
    var status: AgentStatus?
    var hasExited = false
    var divergentBranch: GitBranch?
    var subagents: [Subagent] = []
    var request: String?
}

extension TerminalSummary {
    private enum CodingKeys: String, CodingKey {
        case agent, genericAgent, status, hasExited, divergentBranch, subagents, request
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let generic = try? container.decodeIfPresent(GenericAgent.self, forKey: .genericAgent)
        agent = generic.map { .generic($0) } ?? (try? container.decodeIfPresent(TerminalAgent.self, forKey: .agent))
        status = try container.decodeIfPresent(AgentStatus.self, forKey: .status)
        hasExited = try container.decodeIfPresent(Bool.self, forKey: .hasExited) ?? false
        divergentBranch = try container.decodeIfPresent(GitBranch.self, forKey: .divergentBranch)
        subagents = try container.decodeIfPresent([Subagent].self, forKey: .subagents) ?? []
        request = try container.decodeIfPresent(String.self, forKey: .request)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch agent {
        case .integrated(let integrated): try container.encode(integrated, forKey: .agent)
        case .generic(let generic): try container.encode(generic, forKey: .genericAgent)
        case nil: break
        }
        try container.encodeIfPresent(status, forKey: .status)
        try container.encode(hasExited, forKey: .hasExited)
        try container.encodeIfPresent(divergentBranch, forKey: .divergentBranch)
        try container.encode(subagents, forKey: .subagents)
        try container.encodeIfPresent(request, forKey: .request)
    }
}

struct SidebarActivity: Codable, Equatable, Sendable {
    var terminals: [UUID: TerminalSummary] = [:]
    var branches: [String: GitBranch] = [:]

    var statuses: [UUID: AgentStatus] { terminals.compactMapValues(\.status) }
    var agents: [UUID: TerminalAgent] { terminals.compactMapValues(\.agent) }
}

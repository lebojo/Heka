import Foundation

struct TaskSettings: Codable, Hashable, Sendable {
    var jiraSite = ""
    var jiraEmail = ""
    var credentialsRevision = 0
    var lastProjects: [String: UUID] = [:]

    init() {}

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        jiraSite = try container.decodeIfPresent(String.self, forKey: .jiraSite) ?? ""
        jiraEmail = try container.decodeIfPresent(String.self, forKey: .jiraEmail) ?? ""
        credentialsRevision = try container.decodeIfPresent(Int.self, forKey: .credentialsRevision) ?? 0
        lastProjects = (try? container.decodeIfPresent([String: UUID].self, forKey: .lastProjects)) ?? [:]
    }
}

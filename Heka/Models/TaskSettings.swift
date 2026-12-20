import Foundation

struct TaskSettings: Codable, Hashable, Sendable {
    var lastProjects: [String: UUID] = [:]
    var startedWork: [StartedWork] = []

    static let startedWorkLimit = 200

    struct StartedWork: Codable, Hashable, Sendable {
        let itemID: String
        let projectID: UUID
        let branch: String
    }

    init() {}

    mutating func remember(itemID: String, projectID: UUID, branch: String) {
        startedWork.removeAll { $0.itemID == itemID }
        startedWork.append(StartedWork(itemID: itemID, projectID: projectID, branch: branch))
        if startedWork.count > Self.startedWorkLimit { startedWork.removeFirst(startedWork.count - Self.startedWorkLimit) }
    }

    func startedWork(for itemID: String) -> StartedWork? {
        startedWork.last { $0.itemID == itemID }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        lastProjects = (try? container.decodeIfPresent([String: UUID].self, forKey: .lastProjects)) ?? [:]
        startedWork = (try? container.decodeIfPresent([StartedWork].self, forKey: .startedWork)) ?? []
    }
}

import Foundation

struct AgentSkillSet: Installer {
    let skills: [AgentSkillInstaller]

    static func load() async throws -> AgentSkillSet {
        var skills: [AgentSkillInstaller] = []
        for name in AgentSkillInstaller.names { skills.append(try await AgentSkillInstaller.load(name)) }
        return AgentSkillSet(skills: skills)
    }

    var status: InstallationStatus {
        Self.status(combining: skills.map(\.status))
    }

    var pendingUpdate: String? {
        let statuses = skills.map(\.status)
        guard Self.status(combining: statuses) == .outdated else { return nil }
        return zip(skills, statuses)
            .filter { $0.1 == .outdated || $0.1 == .notInstalled }
            .map { $0.0.updateLabel }
            .joined(separator: " + ")
    }

    static func status(combining statuses: [InstallationStatus]) -> InstallationStatus {
        if statuses.allSatisfy({ $0 == .notInstalled }) { return .notInstalled }
        if statuses.contains(.outdated) || statuses.contains(.notInstalled) { return .outdated }
        if statuses.contains(.incomplete) { return .incomplete }
        return .installed
    }

    func install() throws {
        for skill in skills { try skill.install() }
    }

    func uninstall() throws {
        for skill in skills { try skill.uninstall() }
    }
}

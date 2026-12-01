import SwiftUI

enum OnboardingComponent: CaseIterable, Identifiable, Sendable {
    case command, skill

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .command: "Command in PATH"
        case .skill: "Skill for Agents"
        }
    }

    func load() async throws -> any Installer {
        switch self {
        case .command: try await CommandLineInstaller.load()
        case .skill: try await AgentSkillInstaller.load()
        }
    }
}

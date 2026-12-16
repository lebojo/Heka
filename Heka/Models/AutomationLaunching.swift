import Foundation

struct AutomationLaunch: Equatable, Sendable {
    var projectID: UUID
    var worktreeID: UUID
    var terminalID: UUID
    var branch: String?
}

struct AutomationLaunchError: LocalizedError {
    let message: String
    var launch: AutomationLaunch?
    var errorDescription: String? { message }
}

enum AutomationEnding: Equatable, Sendable {
    case finished
    case failed(String)
}

enum AutomationBlocker: Equatable, Sendable {
    case paused(String)
    case broken(String)

    var reason: String {
        switch self {
        case .paused(let reason), .broken(let reason): reason
        }
    }
}

struct AgentWait: Equatable, Sendable {
    var request: String?
}

@MainActor protocol AutomationLaunching: AnyObject {
    func wait(of launch: AutomationLaunch) -> AgentWait?
    func waitChange(of launch: AutomationLaunch) async
    func blocker(for automation: Automation) -> AutomationBlocker?
    func repository(of automation: Automation) -> String?
    func launch(_ automation: Automation, prompt: String, branch: String?) async throws -> AutomationLaunch
    func ending(of launch: AutomationLaunch) async -> AutomationEnding
}

extension AutomationLaunching {
    func wait(of launch: AutomationLaunch) -> AgentWait? { nil }

    func waitChange(of launch: AutomationLaunch) async {
        do { try await Task.sleep(for: .seconds(3600)) } catch { return }
    }
}

extension AutomationRunContext.Cause {
    var title: String {
        switch self {
        case .manual:
            String(localized: "Run by hand")
        case .schedule(let date):
            String(localized: "Scheduled for \(date.formatted(date: .abbreviated, time: .shortened))")
        case .missedSchedule(let date):
            String(localized: "Catch-up of the run missed on \(date.formatted(date: .abbreviated, time: .shortened))")
        case .events(let occurrences):
            occurrences.prefix(3).map(\.title).joined(separator: "\n")
                + (occurrences.count > 3 ? "\n" + String(localized: "and \(occurrences.count - 3) more") : "")
        }
    }
}

extension AutomationRun {
    mutating func apply(_ launch: AutomationLaunch?) {
        guard let launch else { return }
        projectID = launch.projectID
        worktreeID = launch.worktreeID
        terminalID = launch.terminalID
        branch = launch.branch
    }
}

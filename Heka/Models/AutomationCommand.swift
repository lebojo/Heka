import Foundation

struct AutomationCommand: Codable, Equatable, Sendable {
    var reference: String?
    var name: String?
    var agent: ConversationAgent?
    var model: String?
    var effort: String?
    var mode: String?
    var isEnabled: Bool?
    var usesWorktree: Bool?
    var branch: String?
    var every: String?
    var daily: String?
    var weekly: String?
    var event: String?
    var catchesUp: Bool?
    var skipsPermissions: Bool?

    static let unattendedModes: Set<String> = ["bypasspermissions", "fullaccess", "autopilot"]

    static func isUnattended(mode: String?) -> Bool {
        mode.map { unattendedModes.contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) } ?? false
    }

    var refusesMode: Bool { Self.isUnattended(mode: mode) }

    static var unattendedEditRefusal: WorkspaceError {
        WorkspaceError(message: String(localized: "This automation runs without asking for permission, so an agent can’t change it. Only the user can, in the automation’s editor in Heka. Disabling it is allowed."))
    }

    static var skipPermissionsRefusal: WorkspaceError {
        WorkspaceError(message: String(localized: "--skip-permissions is refused: an agent can’t schedule runs without permission prompts. Only the user can turn it on, in the automation’s editor in Heka."))
    }
    var startsEnvironment: Bool?
    var limit: Int?

    static let defaultHistoryCount = 20

    static let weekdayNames = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    var triggers: [AutomationTrigger] {
        get throws {
            var found: [AutomationTrigger] = []
            if let every { found.append(try Self.interval(every)) }
            if let daily { let time = try Self.time(daily); found.append(.daily(hour: time.hour, minute: time.minute)) }
            if let weekly { found.append(try Self.weekly(weekly)) }
            if let event { found.append(try Self.event(event)) }
            return found
        }
    }

    func trigger() throws -> AutomationTrigger? {
        let found = try triggers
        guard found.count <= 1 else {
            throw WorkspaceError(message: String(localized: "Use only one of --every, --daily, --weekly and --on."))
        }
        return found.first
    }

    func validate() throws {
        _ = try trigger()
        if let limit, !(1...AutomationRun.historyLimit).contains(limit) {
            throw WorkspaceError(message: String(localized: "--limit must be a whole number from 1 to \(AutomationRun.historyLimit)."))
        }
    }

    static func interval(_ text: String) throws -> AutomationTrigger {
        let unit = text.last.map { String($0) } ?? ""
        let digits = ["m", "h", "d"].contains(unit) ? String(text.dropLast()) : text
        guard let amount = Int(digits), (1...AutomationTrigger.maximumInterval).contains(amount) else { throw invalidInterval }
        let minutes = amount * (unit == "h" ? 60 : unit == "d" ? 1440 : 1)
        guard (AutomationTrigger.minimumInterval...AutomationTrigger.maximumInterval).contains(minutes) else { throw invalidInterval }
        return .interval(minutes: minutes)
    }

    static func time(_ text: String) throws -> (hour: Int, minute: Int) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count <= 2, parts[1].count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute) else {
            throw WorkspaceError(message: String(localized: "Use a time such as 03:00 (24-hour, from 00:00 to 23:59)."))
        }
        return (hour, minute)
    }

    static func weekly(_ text: String) throws -> AutomationTrigger {
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw invalidWeekly }
        let days = try parts[0].split(separator: ",").map { name -> Int in
            guard let index = weekdayNames.firstIndex(of: name.lowercased()) else { throw invalidWeekly }
            return index + 1
        }
        guard !days.isEmpty else { throw invalidWeekly }
        let time = try time(String(parts[1]))
        return .weekly(weekdays: Array(Set(days)).sorted(), hour: time.hour, minute: time.minute)
    }

    static func event(_ text: String) throws -> AutomationTrigger {
        switch text {
        case "pr-opened", "mr-opened": return .changeRequestOpened
        case "check-failed": return .checkFailed
        default:
            guard text.hasPrefix("issue-label="), text.count > "issue-label=".count else {
                throw WorkspaceError(message: String(localized: "Unknown event. Use pr-opened, check-failed or issue-label=LABEL."))
            }
            return .issueLabeled(label: String(text.dropFirst("issue-label=".count)))
        }
    }

    private static var invalidInterval: WorkspaceError {
        WorkspaceError(message: String(localized: "--every takes a number of minutes, or a number followed by m, h or d (30m, 6h, 1d), from 5 minutes to 7 days."))
    }

    private static var invalidWeekly: WorkspaceError {
        WorkspaceError(message: String(localized: "--weekly takes days and a time, such as mon,fri@08:15 (days: sun, mon, tue, wed, thu, fri, sat)."))
    }
}

struct AutomationInfo: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var enabled: Bool
    var projectID: UUID
    var agent: String
    var trigger: String
    var nextRun: String?
    var lastRun: AutomationRunInfo?
    var problem: String?
    var paused: String?
}

struct AutomationRunInfo: Codable, Equatable, Sendable {
    var id: UUID
    var started: String
    var ended: String?
    var outcome: String
    var cause: String
    var worktreeID: UUID?
    var terminalID: UUID?
    var branch: String?
    var error: String?

    init(_ run: AutomationRun) {
        id = run.id
        started = run.startedAt.formatted(.iso8601)
        ended = run.endedAt?.formatted(.iso8601)
        outcome = run.outcome.rawValue
        cause = run.cause
        worktreeID = run.worktreeID
        terminalID = run.terminalID
        branch = run.branch
        error = run.error
    }
}

extension AutomationTrigger {
    var summary: String {
        switch self {
        case .interval(let minutes): minutes % 60 == 0 ? "every \(minutes / 60)h" : "every \(minutes)m"
        case .daily(let hour, let minute): String(format: "daily %02d:%02d", hour, minute)
        case .weekly(let days, let hour, let minute):
            "weekly " + days.compactMap { AutomationCommand.weekdayNames.indices.contains($0 - 1) ? AutomationCommand.weekdayNames[$0 - 1] : nil }.joined(separator: ",")
                + String(format: "@%02d:%02d", hour, minute)
        case .changeRequestOpened: "on pr-opened"
        case .checkFailed: "on check-failed"
        case .issueLabeled(let label): "on issue-label=\(label)"
        }
    }
}

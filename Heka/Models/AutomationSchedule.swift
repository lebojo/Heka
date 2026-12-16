import Foundation

extension AutomationTrigger {
    func nextFireDate(after date: Date, anchor: Date, calendar: Calendar) -> Date? {
        switch self {
        case .interval(let minutes):
            let step = TimeInterval(max(minutes, 1) * 60)
            let elapsed = date.timeIntervalSince(anchor)
            guard elapsed >= 0 else { return anchor.addingTimeInterval(step) }
            return anchor.addingTimeInterval((floor(elapsed / step) + 1) * step)
        case .daily(let hour, let minute):
            return calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0),
                                     matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
        case .weekly(let weekdays, let hour, let minute):
            return Set(weekdays).compactMap { weekday in
                calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0, weekday: weekday),
                                  matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward)
            }.min()
        case .changeRequestOpened, .checkFailed, .issueLabeled:
            return nil
        }
    }
}

enum AutomationPlan: Equatable, Sendable {
    case idle
    case wait(until: Date)
    case run(scheduled: Date)
    case catchUp(scheduled: Date)
    case skipMissed(scheduled: Date)

    static let lateTolerance: TimeInterval = 60

    static func schedule(for automation: Automation, now: Date, calendar: Calendar) -> AutomationPlan {
        guard automation.isEnabled else { return .idle }
        let trigger = automation.trigger
        let anchor = automation.activeSince
        let reference = min(max(automation.progress.lastFire ?? anchor, anchor), now)
        guard let next = trigger.nextFireDate(after: reference, anchor: anchor, calendar: calendar) else { return .idle }
        guard next <= now else { return .wait(until: next) }
        let earliestOnTime = max(reference, now.addingTimeInterval(-lateTolerance))
        if let recent = trigger.nextFireDate(after: earliestOnTime, anchor: anchor, calendar: calendar), recent <= now {
            return .run(scheduled: recent)
        }
        return automation.catchesUp ? .catchUp(scheduled: next) : .skipMissed(scheduled: next)
    }
}

extension Automation {
    func unseen(_ occurrences: [AutomationOccurrence]) -> [AutomationOccurrence] {
        let seen = Set(progress.seenEvents)
        var kept = Set<String>()
        return occurrences.filter { $0.date > activeSince && !seen.contains($0.id) && kept.insert($0.id).inserted }
    }

    mutating func markSeen(_ occurrences: [AutomationOccurrence]) {
        let seen = Set(progress.seenEvents)
        var added = Set<String>()
        progress.seenEvents += occurrences.map(\.id).filter { !seen.contains($0) && added.insert($0).inserted }
        progress.seenEvents = Array(progress.seenEvents.suffix(AutomationProgress.seenLimit))
    }
}

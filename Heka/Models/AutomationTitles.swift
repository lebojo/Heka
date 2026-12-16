import Foundation

extension AutomationRun.Outcome {
    var title: String {
        switch self {
        case .running: String(localized: "Running")
        case .finished: String(localized: "Finished")
        case .failed: String(localized: "Failed")
        case .skipped: String(localized: "Skipped")
        case .interrupted: String(localized: "Interrupted")
        }
    }

    var symbol: String {
        switch self {
        case .running: "play.circle"
        case .finished: "checkmark.circle"
        case .failed: "xmark.octagon"
        case .skipped: "arrow.uturn.forward.circle"
        case .interrupted: "exclamationmark.circle"
        }
    }
}

extension AutomationTrigger {
    var title: String {
        switch self {
        case .interval(let minutes):
            return minutes % 60 == 0 ? String(localized: "Every \(minutes / 60) h") : String(localized: "Every \(minutes) min")
        case .daily(let hour, let minute):
            let time = String(format: "%02d:%02d", hour, minute)
            return String(localized: "Daily at \(time)")
        case .weekly(let days, let hour, let minute):
            let time = String(format: "%02d:%02d", hour, minute)
            let names = days.compactMap { AutomationCommand.weekdayNames.indices.contains($0 - 1) ? AutomationCommand.weekdayNames[$0 - 1].capitalized : nil }.joined(separator: ", ")
            return String(localized: "Weekly \(names) at \(time)")
        case .changeRequestOpened: return String(localized: "When a pull request opens")
        case .checkFailed: return String(localized: "When a check fails")
        case .issueLabeled(let label): return String(localized: "When an issue is labeled “\(label)”")
        }
    }
}

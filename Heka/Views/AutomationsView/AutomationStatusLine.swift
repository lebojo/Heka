#if os(macOS)
import SwiftUI

struct AutomationStatusLine: View {
    @Environment(AutomationEngine.self) private var engine

    let automation: Automation
    let lastRun: AutomationRun?
    let blocker: AutomationBlocker?

    private var next: String? {
        guard automation.isEnabled, let date = engine.nextRuns[automation.id] else { return nil }
        return String(localized: "Next: \(date.formatted(date: .abbreviated, time: .shortened))")
    }

    private var last: String? {
        guard let lastRun else { return nil }
        return String(localized: "Last: \(lastRun.outcome.title)")
    }

    private var summary: String {
        if !automation.isEnabled { return String(localized: "Disabled") }
        if blocker != nil { return String(localized: "Paused") }
        if let run = engine.store.activeRun(of: automation.id) {
            return [automation.trigger.title, run.waitingSince == nil ? String(localized: "Running") : String(localized: "Waiting for your approval")].joined(separator: " · ")
        }
        let created = automation.createdBy == nil ? nil : String(localized: "Created from the command line")
        return [automation.trigger.title, next, last, created].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Text(summary)
            .font(.caption)
            .foregroundStyle(Color.textSecondary)
            .lineLimit(2)
    }
}
#endif

#if os(macOS)
import SwiftUI

struct AutomationTriggerEditor: View {
    @Binding var trigger: AutomationTrigger

    private var kind: Binding<Kind> {
        Binding(get: { currentKind }, set: { trigger = Self.defaultTrigger(for: $0) })
    }

    private var currentKind: Kind {
        switch trigger {
        case .interval: .interval
        case .daily: .daily
        case .weekly: .weekly
        case .changeRequestOpened: .changeRequestOpened
        case .checkFailed: .checkFailed
        case .issueLabeled: .issueLabeled
        }
    }

    private var minutes: Binding<Int> {
        Binding(get: { if case .interval(let minutes) = trigger { minutes } else { 60 } }, set: { trigger = .interval(minutes: $0) })
    }

    private var label: Binding<String> {
        Binding(get: { if case .issueLabeled(let label) = trigger { label } else { "" } }, set: { trigger = .issueLabeled(label: $0) })
    }

    private var time: Binding<Date> {
        Binding(
            get: {
                let parts = Self.time(of: trigger)
                return Calendar.current.date(bySettingHour: parts.hour, minute: parts.minute, second: 0, of: .now) ?? .now
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                let hour = parts.hour ?? 0, minute = parts.minute ?? 0
                switch trigger {
                case .weekly(let days, _, _): trigger = .weekly(weekdays: days, hour: hour, minute: minute)
                default: trigger = .daily(hour: hour, minute: minute)
                }
            }
        )
    }

    var body: some View {
        Picker("Run", selection: kind) {
            ForEach(Kind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
        }
        switch currentKind {
        case .interval:
            Stepper("Every \(minutes.wrappedValue) minutes", value: minutes, in: AutomationTrigger.minimumInterval...AutomationTrigger.maximumInterval, step: 5)
        case .daily:
            DatePicker("At", selection: time, displayedComponents: .hourAndMinute)
        case .weekly:
            AutomationWeekdayPicker(trigger: $trigger)
            DatePicker("At", selection: time, displayedComponents: .hourAndMinute)
        case .issueLabeled:
            TextField("Label", text: label)
            Text("On GitHub, it runs when the label is added to an issue (read from the repository’s issue events). On GitLab, only new issues that already carry the label are noticed.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        case .changeRequestOpened, .checkFailed:
            EmptyView()
        }
        if !trigger.isSchedule {
            Text("Heka asks GitHub (gh) or GitLab (glab) for new events every few minutes while Heka is open, and runs once per event.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        } else {
            Text("Times use this Mac’s time zone.").font(.caption).foregroundStyle(Color.textSecondary)
        }
    }

    enum Kind: CaseIterable {
        case interval, daily, weekly, changeRequestOpened, checkFailed, issueLabeled

        var title: LocalizedStringKey {
            switch self {
            case .interval: "Every few minutes or hours"
            case .daily: "Every day"
            case .weekly: "On some days of the week"
            case .changeRequestOpened: "A pull or merge request opens"
            case .checkFailed: "A check fails on my PR or the default branch"
            case .issueLabeled: "An issue gets a label"
            }
        }
    }

    private static func time(of trigger: AutomationTrigger) -> (hour: Int, minute: Int) {
        switch trigger {
        case .daily(let hour, let minute), .weekly(_, let hour, let minute): (hour, minute)
        default: (3, 0)
        }
    }

    private static func defaultTrigger(for kind: Kind) -> AutomationTrigger {
        switch kind {
        case .interval: .interval(minutes: 60)
        case .daily: .daily(hour: 3, minute: 0)
        case .weekly: .weekly(weekdays: [2], hour: 9, minute: 0)
        case .changeRequestOpened: .changeRequestOpened
        case .checkFailed: .checkFailed
        case .issueLabeled: .issueLabeled(label: "")
        }
    }
}
#endif

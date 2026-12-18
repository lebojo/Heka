#if os(macOS)
import SwiftUI

struct AutomationWeekdayPicker: View {
    @Binding var trigger: AutomationTrigger

    private var symbols: [String] { Calendar.current.weekdaySymbols }

    var body: some View {
        if case .weekly(let days, let hour, let minute) = trigger {
            HStack {
                ForEach(Array(symbols.enumerated()), id: \.offset) { index, name in
                    Toggle(String(name.prefix(3)), isOn: Binding(
                        get: { days.contains(index + 1) },
                        set: { isOn in
                            let updated = isOn ? Array(Set(days + [index + 1])).sorted() : days.filter { $0 != index + 1 }
                            trigger = .weekly(weekdays: updated, hour: hour, minute: minute)
                        }
                    ))
                    .toggleStyle(.button)
                }
            }
        }
    }
}
#endif

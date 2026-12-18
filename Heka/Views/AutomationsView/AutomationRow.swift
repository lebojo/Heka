#if os(macOS)
import SwiftUI

struct AutomationRow: View {
    @Environment(AutomationEngine.self) private var engine

    let automation: Automation

    private var blocker: AutomationBlocker? { engine.blockers[automation.id] }

    private var lastRun: AutomationRun? { engine.store.history(of: automation.id).last }

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(automation.name).font(.headline)
                AutomationStatusLine(automation: automation, lastRun: lastRun, blocker: blocker)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if automation.progress.problem != nil || blocker != nil {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(blocker == nil ? Color.danger : Color.warning)
                    .help(blocker?.reason ?? automation.progress.problem ?? "")
            }
            Toggle("Enabled", isOn: Binding(
                get: { automation.isEnabled },
                set: { engine.setEnabled(automation.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(engine.store.isReadOnly)
        }
    }
}
#endif

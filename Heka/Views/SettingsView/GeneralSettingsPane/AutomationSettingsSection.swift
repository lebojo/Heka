import SwiftUI

struct AutomationSettingsSection: View {
    @Environment(SettingsStore.self) private var settings

    var body: some View {
        @Bindable var settings = settings
        Section {
            Stepper(value: $settings.automationRunLimit.maximum, in: AutomationRunLimit.range) {
                LabeledContent("Automations running at once", value: settings.automationRunLimit.slots, format: .number)
            }
            Toggle("Runs waiting for your approval count toward this limit", isOn: $settings.automationRunLimit.countsWaitingRuns)
        } header: {
            Text("Automations")
        } footer: {
            Text("An automation that would exceed the limit is skipped and recorded in its history. With the switch on, a run waiting for your approval keeps its slot, so resuming it never exceeds the limit. With it off, waiting runs free their slot, and approving several of them can bring more automations than the limit running at once.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}

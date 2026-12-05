#if os(macOS)
import SwiftUI

struct EnvironmentSwitcherItems: View {
    @Environment(EnvironmentStore.self) private var environments

    private var selection: Binding<UUID> {
        Binding(get: { environments.activeEnvironmentID }, set: { environments.activeEnvironmentID = $0 })
    }

    var body: some View {
        Picker("Environment", selection: selection) {
            ForEach(environments.summaries) { summary in
                Label(summary.switcherTitle, systemImage: summary.displaySymbol.systemName)
                    .tag(summary.id)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
    }
}
#endif

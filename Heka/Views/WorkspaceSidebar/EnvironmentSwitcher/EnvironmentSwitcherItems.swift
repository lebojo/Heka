#if os(macOS)
import SwiftUI

struct EnvironmentSwitcherItems: View {
    @Environment(EnvironmentStore.self) private var environments
    @Environment(WorkspaceSlide.self) private var slide

    private var selection: Binding<UUID> {
        Binding(get: { environments.activeEnvironmentID }, set: { slide.go(to: $0, in: environments) })
    }

    var body: some View {
        Picker("Workspace", selection: selection) {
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

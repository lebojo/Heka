#if os(macOS)
import SwiftUI

struct EnvironmentSwitcherItems: View {
    @Environment(EnvironmentStore.self) private var environments
    @Environment(WorkspaceSlide.self) private var slide

    private var selection: Binding<UUID> {
        Binding(get: { environments.activeWorkspaceID }, set: { slide.go(to: $0, in: environments) })
    }

    var body: some View {
        let summaries = environments.summaries
        ForEach(environments.allEnvironments) { environment in
            let group = summaries.filter { environments.executionID(of: $0.id) == environment.id }
            if !group.isEmpty {
                Section(environment.name) {
                    Picker("Workspace", selection: selection) {
                        ForEach(group) { summary in
                            Label(summary.switcherTitle, systemImage: summary.displaySymbol.systemName)
                                .tag(summary.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
        }
    }
}
#endif

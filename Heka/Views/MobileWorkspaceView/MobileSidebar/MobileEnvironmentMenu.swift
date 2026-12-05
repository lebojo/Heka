import SwiftUI

struct MobileEnvironmentMenu: View {
    @Bindable var store: MobileWorkspaceStore

    private var selection: Binding<UUID> {
        Binding(get: { store.activeEnvironmentID }, set: { store.switchEnvironment(to: $0) })
    }

    private var active: EnvironmentSummary? {
        store.environments.first { $0.id == store.activeEnvironmentID }
    }

    var body: some View {
        Menu("Environment", systemImage: active?.displaySymbol.systemName ?? "laptopcomputer") {
            Picker("Environment", selection: selection) {
                ForEach(store.environments) { summary in
                    Label(summary.switcherTitle, systemImage: summary.displaySymbol.systemName)
                        .tag(summary.id)
                }
            }
            .pickerStyle(.inline)
        }
        .disabled(!store.isConnected)
    }
}

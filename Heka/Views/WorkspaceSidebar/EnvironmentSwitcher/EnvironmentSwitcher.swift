#if os(macOS)
import SwiftUI

struct EnvironmentSwitcher: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general

    @Environment(\.openSettings) private var openSettings
    @Environment(EnvironmentStore.self) private var environments

    @State private var isCreatingWorkspace = false
    @State private var isCreatingContainer = false

    var body: some View {
        Menu {
            EnvironmentSwitcherItems()
            Divider()
            Button("New Workspace…", systemImage: "plus") { isCreatingWorkspace = true }
                .disabled(!environments.canCreateWorkspace)
            if environments.showsContainers {
                Button("New Container Environment…", systemImage: "shippingbox") { isCreatingContainer = true }
                    .disabled(!environments.canCreateEnvironment)
            }
            Button("Manage Workspaces…", systemImage: "slider.horizontal.3") {
                settingsTab = .environments
                openSettings()
            }
        } label: {
            EnvironmentSwitcherLabel(environment: environments.activeEnvironment)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Switch workspace")
        .accessibilityLabel("Switch workspace")
        .accessibilityValue(environments.activeEnvironment.name)
        .sheet(isPresented: $isCreatingWorkspace) { LocalWorkspaceEditor() }
        .sheet(isPresented: $isCreatingContainer) { EnvironmentEditor() }
    }
}
#endif

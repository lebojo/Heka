#if os(macOS)
import SwiftUI

struct EnvironmentSwitcher: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general

    @Environment(\.openSettings) private var openSettings
    @Environment(EnvironmentStore.self) private var environments

    @State private var isCreating = false

    private var canCreate: Bool { environments.availability?.isReady == true && !environments.isReadOnly }

    var body: some View {
        if environments.isFeatureVisible {
            Menu {
                EnvironmentSwitcherItems()
                Divider()
                Button("New Environment…", systemImage: "plus") { isCreating = true }
                    .disabled(!canCreate)
                Button("Manage Environments…", systemImage: "slider.horizontal.3") {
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
            .help("Switch environment")
            .accessibilityLabel("Switch environment")
            .accessibilityValue(environments.activeEnvironment.name)
            .sheet(isPresented: $isCreating) { EnvironmentEditor() }
        }
    }
}
#endif

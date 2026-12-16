#if os(macOS)
import SwiftUI

struct EnvironmentSwitcher: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general

    @Environment(\.openSettings) private var openSettings
    @Environment(EnvironmentStore.self) private var environments

    @State private var creating: NewEnvironmentKind?

    var body: some View {
        Menu {
            EnvironmentSwitcherItems()
            Divider()
            NewEnvironmentItems(creating: $creating)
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
        .sheet(item: $creating) { NewEnvironmentSheet(kind: $0) }
    }
}
#endif

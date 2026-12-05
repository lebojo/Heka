#if os(macOS)
import SwiftUI

struct EnvironmentSwitcher: View {
    @Environment(EnvironmentStore.self) private var environments

    private var isVisible: Bool {
        environments.availability?.isFeatureVisible == true || !environments.environments.isEmpty
    }

    var body: some View {
        if isVisible {
            Menu {
                EnvironmentSwitcherItems()
                Divider()
                EnvironmentSettingsLink(title: "New Environment…", systemImage: "plus")
                EnvironmentSettingsLink(title: "Manage Environments…", systemImage: "slider.horizontal.3")
            } label: {
                EnvironmentSwitcherLabel(environment: environments.activeEnvironment)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Switch environment")
            .accessibilityLabel("Switch environment")
        }
    }
}
#endif

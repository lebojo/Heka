import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsTab.storageKey) private var storedTab = SettingsTab.general

    @Environment(EnvironmentStore.self) private var environments

    private var selection: Binding<SettingsTab> {
        Binding(
            get: { storedTab == .environments && !environments.isFeatureVisible ? .general : storedTab },
            set: { storedTab = $0 }
        )
    }

    var body: some View {
        TabView(selection: selection) {
            Tab("General", systemImage: "gearshape", value: SettingsTab.general) { GeneralSettingsPane() }
            Tab("Display", systemImage: "rectangle.split.2x1", value: SettingsTab.display) { TerminalSettingsPane() }
            Tab("Agents", systemImage: "sparkles", value: SettingsTab.agents) { AgentSettingsPane() }
            if environments.isFeatureVisible {
                Tab("Environments", systemImage: "cube", value: SettingsTab.environments) { EnvironmentSettingsPane() }
            }
            Tab("Prompts", systemImage: "text.bubble", value: SettingsTab.prompts) { PromptSettingsPane() }
            Tab("Shortcuts", systemImage: "keyboard", value: SettingsTab.shortcuts) { ShortcutSettingsPane() }
            Tab("Mobile Control", systemImage: "iphone", value: SettingsTab.mobileControl) { HostSettingsPane() }
        }
        .frame(width: Dimension.Settings.width)
        .frame(minHeight: Dimension.Settings.minHeight, idealHeight: Dimension.Settings.idealHeight)
    }
}

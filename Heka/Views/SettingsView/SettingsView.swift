import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsTab.storageKey) private var storedTab = SettingsTab.general

    @Environment(EnvironmentStore.self) private var environments

    private var tab: SettingsTab {
        storedTab == .environments && !environments.isFeatureVisible ? .general : storedTab
    }

    private var tabs: [SettingsTab] {
        SettingsTab.allCases.filter { $0 != .environments || environments.isFeatureVisible }
    }

    private var selection: Binding<SettingsTab?> {
        Binding(
            get: { tab },
            set: { if let newTab = $0 { storedTab = newTab } }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(tabs, id: \.self, selection: selection) { tab in
                Label { Text(tab.title) } icon: { Image(systemName: tab.systemImage) }
            }
            .navigationSplitViewColumnWidth(Dimension.Settings.sidebarWidth)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch tab {
                case .general: GeneralSettingsPane()
                case .display: TerminalSettingsPane()
                case .agents: AgentSettingsPane()
                case .environments: EnvironmentSettingsPane()
                case .prompts: PromptSettingsPane()
                case .shortcuts: ShortcutSettingsPane()
                case .mobileControl: HostSettingsPane()
                }
            }
            .navigationTitle(Text(tab.title))
        }
        .frame(width: Dimension.Settings.width)
        .frame(minHeight: Dimension.Settings.minHeight, idealHeight: Dimension.Settings.idealHeight)
    }
}

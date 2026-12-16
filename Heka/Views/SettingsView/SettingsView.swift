import SwiftUI

struct SettingsView: View {
    @AppStorage(SettingsTab.storageKey) private var storedTab = SettingsTab.general

    private var selection: Binding<SettingsTab?> {
        Binding(
            get: { storedTab },
            set: { if let newTab = $0 { storedTab = newTab } }
        )
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(SettingsTab.allCases, id: \.self, selection: selection) { tab in
                Label { Text(tab.title) } icon: { Image(systemName: tab.systemImage) }
            }
            .navigationSplitViewColumnWidth(Dimension.Settings.sidebarWidth)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Group {
                switch storedTab {
                case .general: GeneralSettingsPane()
                case .display: TerminalSettingsPane()
                case .agents: AgentSettingsPane()
                case .environments: EnvironmentSettingsPane()
                case .prompts: PromptSettingsPane()
                case .tasks: TaskSettingsPane()
                case .shortcuts: ShortcutSettingsPane()
                case .dictation: DictationSettingsPane()
                case .mobileControl: HostSettingsPane()
                }
            }
            .navigationTitle(Text(storedTab.title))
        }
        .frame(width: Dimension.Settings.width)
        .frame(minHeight: Dimension.Settings.minHeight, idealHeight: Dimension.Settings.idealHeight)
    }
}

import SwiftUI

struct GeneralSettingsPane: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section("Ask for Confirmation") {
                Toggle("Before removing a project", isOn: $settings.confirmations.onProjectRemoval)
                Toggle("Before closing a terminal", isOn: $settings.confirmations.onTerminalClosing)
            }
            AgentNotificationSettingsSection(settings: $settings.notifications)
            WorktreeFolderSettings()
            BrowserSettingsSection()
            McpAppSettingsSection()
            Section("Introduction") {
                OnboardingReplayButton(store: store)
            }
            AboutSettingsSection()
        }
        .formStyle(.grouped)
    }
}

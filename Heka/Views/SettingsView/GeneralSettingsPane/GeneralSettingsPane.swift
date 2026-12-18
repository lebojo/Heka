import SwiftUI

struct GeneralSettingsPane: View {
    @AppStorage("editorVimMode") private var isVimEnabled = false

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
            AutomationSettingsSection()
            BrowserSettingsSection()
            McpAppSettingsSection()
            Section {
                Toggle("Vim keys in the code editor", isOn: $isVimEnabled)
                Button("Reset Language Server Permissions") { settings.languageServers.revokeAll() }
                    .disabled(settings.languageServers.isEmpty)
            } header: {
                Text("Code Editor")
            } footer: {
                Text("Normal, insert and visual modes with the usual motions, operators and text objects. The mode shows in the editor’s status bar. Language servers start only in projects you allowed the first time you use code navigation there: resetting asks again, and a running server stops at the latest after 10 minutes without a request.")
            }
            Section("Introduction") {
                OnboardingReplayButton(store: store)
            }
            AboutSettingsSection()
        }
        .formStyle(.grouped)
    }
}

import SwiftUI

struct TerminalScrollbackSettingsSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        @Bindable var settings = settings
        Section {
            Toggle("Restore terminal content after relaunch", isOn: $settings.scrollback.isEnabled)
            Picker("Lines kept per terminal", selection: $settings.scrollback.lines) {
                ForEach(ScrollbackRestoration.lineChoices, id: \.self) { lines in
                    Text(lines, format: .number).tag(lines)
                }
            }
            .disabled(!settings.scrollback.isEnabled)
        } header: {
            Text("Content")
        } footer: {
            Text("Saved in ~/Library/Application Support/Heka/Scrollback, readable only by you. It can include secrets printed in a terminal. Turning this off deletes the saved files. Full-screen programs and terminals that resume an agent session are not restored.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
        .onChange(of: settings.scrollback.isEnabled) { _, isEnabled in
            if !isEnabled { store.sessions.discardScrollbacks() }
        }
    }
}

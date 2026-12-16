import SwiftUI

struct McpAppSettingsSection: View {
    @AppStorage(McpAppSettings.opensAutomaticallyKey) private var opensAutomatically = false

    var body: some View {
        Section {
            Toggle("Open MCP Apps automatically", isOn: $opensAutomatically)
        } header: {
            Text("MCP Apps")
        } footer: {
            Text("An MCP server can return an interactive view with a tool result. Heka shows a card and loads the view only when you open it. With this option on, the view opens by itself when no other view is open. Views run in a locked-down web view: no cookies, no files, no camera or microphone, links open in your browser after you confirm.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
    }
}

import SwiftUI

struct BrowserSettingsSection: View {
    @AppStorage(BrowserSettings.allowsAgentJavaScriptKey) private var allowsAgentJavaScript = false

    @State private var isConfirmingClear = false
    @State private var phase = Phase.idle

    var body: some View {
        Section {
            Toggle("Let agents run JavaScript in browser panes", isOn: $allowsAgentJavaScript)
            LabeledContent {
                Button("Clear Browsing Data…") { isConfirmingClear = true }.disabled(phase == .clearing)
            } label: {
                switch phase {
                case .idle: Text("Cookies, logins and caches of the browser pane")
                case .clearing: ProgressView("Clearing…").controlSize(.small)
                case .cleared: Text("Browsing data cleared.")
                }
            }
        } header: {
            Text("Browser")
        } footer: {
            Text("Browser panes keep their logins in a store of their own, separate from Safari. With the JavaScript option on, an agent can run code in the pages you open with heka browser eval; it is off by default.")
                .font(.caption).foregroundStyle(Color.textSecondary)
        }
        .confirmationDialog("Clear all browsing data?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
            Button("Erase Browsing Data", role: .destructive) { clear() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You will be signed out of the sites opened in browser panes. Open pages keep what they already loaded until you reload them.") }
    }

    private enum Phase {
        case idle, clearing, cleared
    }

    private func clear() {
        phase = .clearing
        Task {
            await BrowserPages.shared.clearBrowsingData()
            phase = .cleared
        }
    }
}

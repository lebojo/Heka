import SwiftUI

struct OnboardingScrollbackSection: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(WorkspaceStore.self) private var store

    var body: some View {
        Section {
            Toggle("Restore terminal content after relaunch", isOn: Bindable(settings).scrollback.isEnabled)
        } header: {
            Text("Terminal Content")
        } footer: {
            Text("Heka saves what your terminals display so it can restore it after a relaunch. The files are stored unencrypted on this Mac, readable only by your user account, and can contain secrets shown in a terminal. Turn this off to stop saving and delete them. You can change it later in Settings → Terminal.")
                .font(.caption)
                .foregroundStyle(Color.textSecondary)
        }
        .onChange(of: settings.scrollback.isEnabled) { _, isEnabled in
            if !isEnabled { store.sessions.discardScrollbacks() }
        }
    }
}

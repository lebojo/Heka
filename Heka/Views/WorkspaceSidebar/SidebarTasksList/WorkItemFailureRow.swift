#if os(macOS)
import SwiftUI

struct WorkItemFailureRow: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general

    @Environment(\.openSettings) private var openSettings

    let error: WorkItemError

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(error.message)
                .font(Font.callout)
                .foregroundStyle(error.isMuted ? Color.textSecondary : Color.danger)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            if error.needsSettings {
                Button("Open Settings") {
                    settingsTab = .tasks
                    openSettings()
                }
            }
        }
    }
}
#endif

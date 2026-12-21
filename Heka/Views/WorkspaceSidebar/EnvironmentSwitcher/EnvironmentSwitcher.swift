#if os(macOS)
import SwiftUI

struct EnvironmentSwitcher: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general

    @Environment(\.openSettings) private var openSettings
    @Environment(EnvironmentStore.self) private var environments

    @State private var creating: NewEnvironmentKind?
    @State private var isRenaming = false

    let showsEnvironment: Bool

    var body: some View {
        Menu {
            EnvironmentSwitcherItems()
            Divider()
            NewEnvironmentItems(creating: $creating)
            Button("Rename…", systemImage: "pencil") { isRenaming = true }
                .disabled(environments.isReadOnly)
            Button("Manage Workspaces…", systemImage: "slider.horizontal.3") {
                settingsTab = .environments
                openSettings()
            }
        } label: {
            EnvironmentSwitcherLabel(workspace: environments.activeWorkspace, showsEnvironment: showsEnvironment)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Switch workspace")
        .accessibilityLabel("Switch workspace")
        .accessibilityValue(environments.activeWorkspace.name)
        .sheet(item: $creating) { NewEnvironmentSheet(kind: $0) }
        .sheet(isPresented: $isRenaming) { WorkspaceEditSheet(workspace: environments.activeWorkspace) }
    }
}
#endif

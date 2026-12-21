#if os(macOS)
import SwiftUI

struct EnvironmentSwitcher: View {
    @AppStorage(SettingsTab.storageKey) private var settingsTab = SettingsTab.general

    @Environment(\.openSettings) private var openSettings
    @Environment(EnvironmentStore.self) private var environments

    @State private var creating: NewEnvironmentKind?
    @State private var renaming: HekaWorkspace?

    let showsEnvironment: Bool

    var body: some View {
        Menu {
            EnvironmentSwitcherItems()
            Divider()
            NewEnvironmentItems(creating: $creating)
            Button("Rename…", systemImage: "pencil") { renaming = environments.activeWorkspace }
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
        .fixedSize(horizontal: false, vertical: true)
        .help("Switch workspace")
        .accessibilityLabel("Switch workspace")
        .accessibilityValue(environments.activeWorkspace.name)
        .sheet(item: $creating) { NewEnvironmentSheet(kind: $0) }
        .sheet(item: $renaming) { WorkspaceEditSheet(workspace: $0) }
    }
}
#endif

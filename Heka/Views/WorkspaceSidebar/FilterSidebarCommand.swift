#if os(macOS)
import SwiftUI

struct FilterSidebarCommand: Commands {
    @FocusedValue(\.workspacePresentation) private var presentation

    var body: some Commands {
        CommandGroup(after: .sidebar) {
            Button("Filter Sidebar") { presentation?.sidebarFilterRequests += 1 }
                .keyboardShortcut(.filterSidebar)
                .disabled(presentation == nil)
        }
    }
}
#endif

#if os(macOS)
import SwiftUI

struct SidebarTerminalCount: View {
    @Environment(WorkspaceStore.self) private var store

    let workspaceID: UUID

    var body: some View {
        let terminals = store.terminals(in: workspaceID)
        HStack(spacing: Spacing.s) {
            Image(systemName: "terminal")
            Text("\(terminals.count) terminals")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(terminals.count { store.sessions.session($0.id)?.hasExited == false }) open")
        }
        .font(Font.s).foregroundStyle(Color.textSecondary)
        .padding(.horizontal, Spacing.l).padding(.bottom, Spacing.s)
    }
}
#endif

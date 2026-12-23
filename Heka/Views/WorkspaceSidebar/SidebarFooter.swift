import SwiftUI

struct SidebarFooter: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(EnvironmentStore.self) private var environments

    private var showsStrip: Bool { !environments.environments.isEmpty }

    var body: some View {
        if showsStrip || store.isImporting {
            VStack(spacing: 0) {
                Divider()
                if showsStrip { WorkspaceStrip().padding(.bottom, Spacing.m) }
                if store.isImporting {
                    HStack(spacing: Spacing.s) {
                        Text("Importing repositories…")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        ProgressView().controlSize(.mini)
                    }
                    .font(Font.s).foregroundStyle(Color.textSecondary)
                    .padding(Spacing.l)
                }
            }
        }
    }
}

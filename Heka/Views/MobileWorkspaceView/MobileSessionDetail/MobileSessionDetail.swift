import SwiftUI

struct MobileSessionDetail: View {
    @Environment(\.horizontalSizeClass) private var sizeClass

    @Binding var settingsVisible: Bool
    @Binding var inspectorVisible: Bool

    let mode: SessionDisplayMode
    let store: MobileWorkspaceStore

    var body: some View {
        Group {
            if let context = store.context {
                VStack(spacing: 0) {
                    MobileSessionHeader(project: context.project.name, worktree: context.worktree.name,
                                        agent: store.terminalSummary(context.terminal.id)?.agent)
                    Divider()
                    if let session = store.session {
                        MobileSessionContent(mode: mode, context: context, session: session, store: store)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    if !store.isConnected {
                        Button(store.statusText) { settingsVisible = true }.font(Font.caption).padding()
                    }
                }
                .navigationTitle(context.terminal.name)
            } else {
                MobileSessionPlaceholder(settingsVisible: $settingsVisible, isConnected: store.isConnected)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let context = store.context {
                if sizeClass == .compact {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") { settingsVisible = true }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Terminal", systemImage: "plus") { Task { await store.newTerminal(in: context) } }
                        .disabled(!store.isConnected)
                }
                if #available(iOS 26, *) {
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Right Panel", systemImage: "sidebar.right") { inspectorVisible.toggle() }
                    .labelStyle(.iconOnly)
                    .help(inspectorVisible ? "Hide Right Panel" : "Show Right Panel")
                    .accessibilityLabel("Show or hide the right panel")
            }
        }
    }
}

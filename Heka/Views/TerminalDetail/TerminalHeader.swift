import AppKit
import SwiftUI

struct TerminalHeader: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(WorkspacePresentation.self) private var presentation
    @Environment(WindowState.self) private var window

    let store: WorkspaceStore
    let context: TerminalContext

    var body: some View {
        HStack(spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                Image(systemName: "shippingbox").foregroundStyle(Color.textSecondary)
                Text(context.project.name).fontWeight(.medium)
                Image(systemName: "chevron.right").font(Font.xxs).foregroundStyle(Color.textTertiary)
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Color.textSecondary)
                Text(context.worktree.name).foregroundStyle(Color.textSecondary)
                if let branch = store.sessions.branch(for: context.terminal.id, initialPath: context.worktree.path) {
                    BranchBadge(branch: branch).frame(maxWidth: Dimension.Badge.detailMaxWidth)
                }
                TerminalAccountBadge(store: store, terminalID: context.terminal.id)
            }
            .padding(.trailing, Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
            if store.coordination.state.hasActivity(for: context.terminal.id) {
                Button { presentation.coordinationTerminal = context.terminal.id } label: { Image(systemName: "point.3.connected.trianglepath.dotted") }
                    .buttonStyle(.borderless).help("Messages and Tasks")
                    .accessibilityLabel("Show messages and tasks")
            }
            Button { split(.horizontal) } label: { Image(systemName: "rectangle.split.2x1") }
                .buttonStyle(.borderless).help(Text("Split Right (\(ShortcutAction.splitRight.symbols))"))
                .accessibilityLabel("Split terminal right")
                .keyboardShortcut(.splitRight)
            Button { split(.vertical) } label: { Image(systemName: "rectangle.split.1x2") }
                .buttonStyle(.borderless).help(Text("Split Down (\(ShortcutAction.splitDown.symbols))"))
                .accessibilityLabel("Split terminal down")
                .keyboardShortcut(.splitDown)
            Button { openBrowser() } label: { Image(systemName: "globe") }
                .buttonStyle(.borderless).help(Text("Open Browser (\(ShortcutAction.openBrowser.symbols))"))
                .accessibilityLabel("Open browser pane")
            Button(action: addTerminal) { Label("Terminal", systemImage: "plus") }
                .buttonStyle(.borderless).help("New terminal in this worktree")
                .keyboardShortcut(.newTerminal)
        }
        .font(Font.m).lineLimit(1).padding(.horizontal, Spacing.xl).frame(height: Dimension.Detail.headerHeight)
    }

    private func addTerminal() {
        guard let current = window.selectedContext else { return }
        store.openTerminal(projectID: current.project.id, worktreeID: current.worktree.id, launch: settings.agentLaunch)
    }

    private func openBrowser() {
        store.openBrowser(in: context.worktree.id)
    }

    private func split(_ axis: SplitAxis) {
        guard let current = window.selectedContext else { return }
        let launch = settings.agentLaunch
        let runtime = store.nativeRuntime(for: launch, on: .newTerminal, projectID: current.project.id)
        do {
            let added = try store.splitTerminal(current.terminal.id, axis: axis, command: runtime == nil ? launch.command(on: .newTerminal) : [])
            store.startNative(runtime, launch: launch, in: added)
        }
        catch { store.errorMessage = error.localizedDescription }
    }
}

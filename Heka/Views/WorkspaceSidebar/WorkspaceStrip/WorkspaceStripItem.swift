#if os(macOS)
import SwiftUI

struct WorkspaceStripItem: View {
    @Environment(EnvironmentStore.self) private var environments
    @Environment(WorkspaceSlide.self) private var slide

    @State private var isEditing = false
    @State private var confirmsDeletion = false
    @State private var failure: String?

    let summary: EnvironmentSummary

    private var isActive: Bool { summary.id == environments.activeWorkspaceID }
    private var tint: Color { summary.tint?.color ?? Color.textSecondary }
    private var workspace: HekaWorkspace? { environments.workspace(summary.id) }
    private var failureIsPresented: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }

    var body: some View {
        Button { slide.go(to: summary.id, in: environments) } label: {
            Image(systemName: summary.displaySymbol.systemName)
                .foregroundStyle(tint)
                .frame(width: IconSize.l, height: IconSize.l)
                .background(isActive ? tint.opacity(0.2) : Color.clear, in: RoundedRectangle(cornerRadius: Radius.m))
                .overlay(alignment: .topTrailing) {
                    if summary.activeAgents > 0 {
                        Circle().fill(Color.success).frame(width: Spacing.s, height: Spacing.s)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(summary.switcherTitle)
        .accessibilityLabel(summary.switcherTitle)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .contextMenu {
            if let workspace {
                Button("Edit…") { isEditing = true }
                Button("Move Left") { move(by: -1) }
                Button("Move Right") { move(by: 1) }
                if !workspace.isDefault {
                    Divider()
                    Button("Delete…", role: .destructive) { confirmsDeletion = true }
                }
            }
        }
        .sheet(isPresented: $isEditing) { workspace.map { WorkspaceEditSheet(workspace: $0) } }
        .sheet(isPresented: $confirmsDeletion) { workspace.map { WorkspaceDeletionSheet(workspace: $0) } }
        .alert("Couldn’t change “\(summary.name)”", isPresented: failureIsPresented) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func move(by offset: Int) {
        do { try environments.move(summary.id, by: offset) }
        catch { failure = error.localizedDescription }
    }
}
#endif

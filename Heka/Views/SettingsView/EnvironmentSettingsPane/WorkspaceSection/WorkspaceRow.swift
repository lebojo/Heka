#if os(macOS)
import SwiftUI

struct WorkspaceRow: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(WorkspaceStore.self) private var workspaceStore

    @State private var isEditing = false
    @State private var confirmsDeletion = false
    @State private var failure: String?

    let workspace: HekaWorkspace

    private var failureIsPresented: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: store.displaySymbol(of: workspace).systemName)
                .font(Font.xl)
                .foregroundStyle(store.tint(of: workspace)?.color ?? Color.textSecondary)
                .frame(width: IconSize.l)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(workspace.name)
                Text(store.environment(workspace.environmentID)?.name ?? "")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                Text("\(workspaceStore.projects(inWorkspace: workspace.id).count) projects")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button("Edit…") { isEditing = true }
                    .disabled(store.isReadOnly)
                Button("Move Up") { move(by: -1) }
                Button("Move Down") { move(by: 1) }
                if !workspace.isDefault {
                    Divider()
                    Button("Delete…", role: .destructive) { confirmsDeletion = true }
                        .disabled(store.isReadOnly)
                }
            } label: {
                Label("More Actions", systemImage: "ellipsis.circle")
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More Actions")
        }
        .sheet(isPresented: $isEditing) { WorkspaceEditSheet(workspace: workspace) }
        .sheet(isPresented: $confirmsDeletion) { WorkspaceDeletionSheet(workspace: workspace) }
        .alert("Couldn’t change “\(workspace.name)”", isPresented: failureIsPresented) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func move(by offset: Int) {
        do { try store.move(workspace.id, by: offset) }
        catch { failure = error.localizedDescription }
    }
}
#endif

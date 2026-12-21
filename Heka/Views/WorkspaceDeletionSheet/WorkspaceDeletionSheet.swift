#if os(macOS)
import SwiftUI

struct WorkspaceDeletionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceStore.self) private var workspaceStore
    @Environment(FloatingTerminalStore.self) private var floating
    @Environment(EnvironmentStore.self) private var store

    @State private var error: String?

    let workspace: HekaWorkspace

    private var projects: [Project] { workspaceStore.projects(inWorkspace: workspace.id) }
    private var openTerminals: Int { workspaceStore.openTerminalCount(inWorkspace: workspace.id) }
    private var destinationName: String { store.workspace(workspace.environmentID)?.name ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: "Delete “\(workspace.name)”?", systemImage: "trash", tint: Color.danger)
            Text("Its projects move back to “\(destinationName)” and keep their terminals. No file is deleted.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if floating.terminalCount(ofWorkspace: workspace.id) > 0 {
                Text("Its floating terminals are closed too.")
                    .font(Font.callout).foregroundStyle(Color.textSecondary)
            }
            if projects.isEmpty {
                Text("This workspace has no projects.").foregroundStyle(Color.textSecondary)
            } else {
                Text("\(projects.count) projects").font(Font.callout)
                if openTerminals > 0 {
                    Text("\(openTerminals) open terminals").font(Font.callout).foregroundStyle(Color.textSecondary)
                }
                List(projects) { project in
                    Label(project.name, systemImage: project.appearance.displaySymbol.systemName)
                }
                .frame(maxHeight: Dimension.Sheet.projectListMaxHeight)
            }
            if let error {
                ErrorMessage(text: error)
            }
            HStack(spacing: Spacing.s) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Delete Workspace", role: .destructive) { delete() }
                    .buttonStyle(.borderedProminent).tint(Color.danger)
                    .disabled(store.isReadOnly || workspace.isDefault)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
    }

    private func delete() {
        do {
            try store.removeWorkspace(workspace.id)
            if workspaceStore.activeWorkspaceID == workspace.id { workspaceStore.switchEnvironment(to: workspace.environmentID) }
            workspaceStore.dissolveWorkspace(workspace.id)
            floating.forgetWorkspace(workspace.id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif

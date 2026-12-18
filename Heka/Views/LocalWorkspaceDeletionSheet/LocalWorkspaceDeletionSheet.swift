#if os(macOS)
import SwiftUI

struct LocalWorkspaceDeletionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(FloatingTerminalStore.self) private var floating
    @Environment(EnvironmentStore.self) private var store

    @State private var error: String?

    let environment: HekaEnvironment

    private var projects: [Project] { workspace.projects(inEnvironment: environment.id) }
    private var openTerminals: Int { workspace.openTerminalCount(inEnvironment: environment.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: "Delete “\(environment.name)”?", systemImage: "trash", tint: Color.danger)
            Text("Its projects move back to This Mac and keep their terminals. No file is deleted.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if floating.terminalCount(ofWorkspace: environment.id) > 0 {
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
                    .disabled(store.isReadOnly)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
    }

    private func delete() {
        do {
            try store.remove(environment.id)
            if workspace.activeEnvironmentID == environment.id { workspace.switchEnvironment(to: HekaEnvironment.mainID) }
            workspace.dissolveWorkspace(environment.id)
            floating.forgetWorkspace(environment.id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif

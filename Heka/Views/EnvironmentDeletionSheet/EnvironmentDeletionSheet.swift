import SwiftUI

struct EnvironmentDeletionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(EnvironmentController.self) private var controller

    @State private var report: EnvironmentDeletionReport?
    @State private var deletion: Task<Void, Never>?
    @State private var error: String?

    let environment: HekaEnvironment

    private var isDeleting: Bool { deletion != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label {
                Text("Delete “\(environment.name)”?")
            } icon: {
                Image(systemName: "trash").foregroundStyle(Color.danger)
            }
            .font(Font.sheetTitle)
            Text("The environment stops and Heka forgets it. Its projects leave the sidebar; shared volumes are kept.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            EnvironmentDeletionSummary(report: report,
                                       openTerminals: workspace.openTerminalCount(inEnvironment: environment.id),
                                       projects: workspace.projects(inEnvironment: environment.id).count,
                                       home: controller.homeFolder(for: environment.id))
            if let error {
                Text(error)
                    .font(Font.callout).foregroundStyle(Color.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: Spacing.s) {
                Button(role: .destructive) { delete(keepHome: false) } label: {
                    Text("Move Environment to Trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(Color.danger)
                Button(role: .destructive) { delete(keepHome: true) } label: {
                    Text("Delete Container Only").frame(maxWidth: .infinity)
                }
                Button { dismiss() } label: {
                    Text("Cancel").frame(maxWidth: .infinity)
                }
                .keyboardShortcut(.cancelAction)
                if isDeleting {
                    ProgressView().controlSize(.small)
                }
            }
            .disabled(isDeleting)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
        .interactiveDismissDisabled(isDeleting)
        .task { report = await controller.deletionReport(for: environment.id) }
    }

    private func delete(keepHome: Bool) {
        guard !isDeleting else { return }
        error = nil
        deletion = Task {
            do {
                try workspace.forgetEnvironment(environment.id)
                try await controller.delete(environment.id, keepHome: keepHome)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            deletion = nil
        }
    }
}

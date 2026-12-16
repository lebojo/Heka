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
    private var openTerminals: Int { workspace.openTerminalCount(inEnvironment: environment.id) }
    private var projectCount: Int { workspace.projects(inEnvironment: environment.id).count }
    private var home: URL { controller.homeFolder(for: environment.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: "Delete “\(environment.name)”?", systemImage: "trash", tint: Color.danger)
            if let spec = environment.ssh {
                Text("Heka disconnects from the host and forgets it. Nothing is deleted on the host.")
                    .font(Font.callout).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                SSHDeletionSummary(report: report, openTerminals: openTerminals, host: spec.displayName)
            } else {
                Text("The environment stops and Heka forgets it. Its projects leave the sidebar; shared volumes are kept.")
                    .font(Font.callout).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                EnvironmentDeletionSummary(report: report, openTerminals: openTerminals, projects: projectCount, home: home)
            }
            if let error {
                ErrorMessage(text: error)
            }
            HStack(spacing: Spacing.s) {
                if isDeleting {
                    ProgressView().controlSize(.small)
                }
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isDeleting)
                if environment.isSSH {
                    Button("Forget Host", role: .destructive) { delete(keepHome: false) }
                        .buttonStyle(.borderedProminent).tint(Color.danger)
                        .disabled(isDeleting)
                } else {
                    Button("Delete Container Only", role: .destructive) { delete(keepHome: true) }
                        .disabled(isDeleting)
                    Button("Move Environment to Trash", role: .destructive) { delete(keepHome: false) }
                        .buttonStyle(.borderedProminent).tint(Color.danger)
                        .disabled(isDeleting)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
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
                try workspace.ensureEnvironmentCanBeForgotten(environment.id)
                try await controller.delete(environment.id, keepHome: keepHome)
                workspace.forgetDeletedEnvironment(environment.id)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            deletion = nil
        }
    }
}

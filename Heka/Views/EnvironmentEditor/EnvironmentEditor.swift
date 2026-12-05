import SwiftUI

struct EnvironmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    @State private var name = ""
    @State private var appearance = SidebarAppearance(kind: .project, symbol: .cube)
    @State private var image = ContainerSpec.defaultImage
    @State private var cpus: Int?
    @State private var memory: String?
    @State private var permissions = EnvironmentPermissionOverride.followSettings
    @State private var template = EnvironmentTemplate.clean
    @State private var createdID: UUID?
    @State private var submission: Task<Void, Never>?
    @State private var error: String?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedImage: String { image.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSubmitting: Bool { submission != nil }
    private var isDuplicate: Bool {
        store.allEnvironments.contains { $0.id != createdID && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }
    private var operation: EnvironmentOperation? { createdID.flatMap { controller.operations[$0] } }
    private var canSubmit: Bool {
        guard !isSubmitting, store.availability?.isReady == true, !store.isReadOnly else { return false }
        return !trimmedName.isEmpty && !isDuplicate && (trimmedImage.isEmpty || ContainerArguments.isValidImage(trimmedImage))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: "New Environment", systemImage: appearance.displaySymbol.systemName, tint: appearance.color)
            Text("An environment is like another computer: a Linux container with its own projects, tools, agents and sign-ins. Its home folder stays on this Mac.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                NameField(name: $name, placeholder: "Work", isDuplicate: isDuplicate,
                          duplicateMessage: "An environment with this name already exists.")
                SidebarAppearancePicker(appearance: $appearance)
                EnvironmentImageField(image: $image)
                EnvironmentResourceFields(cpus: $cpus, memory: $memory, permissions: $permissions)
                EnvironmentTemplateField(template: $template)
                    .disabled(createdID != nil)
            }
            .onSubmit { submit() }
            .disabled(isSubmitting)
            if let report = createdID.flatMap({ controller.templateReports[$0] }) {
                EnvironmentTemplateSummary(report: report)
            }
            if let operation {
                EnvironmentOperationProgress(operation: operation)
            } else if let error {
                ErrorMessage(text: error)
            }
            HStack(spacing: Spacing.s) {
                Button(isSubmitting ? "Stop" : "Cancel") {
                    if isSubmitting { submission?.cancel() } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                Button(createdID == nil ? "Create" : "Try Again") { submit() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSubmit)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
        .interactiveDismissDisabled(isSubmitting)
        .task {
            if store.availability == nil { await controller.refreshAvailability() }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        error = nil
        submission = Task {
            do {
                let id = try createdID.map(applyChanges) ?? createEnvironment()
                createdID = id
                try await controller.start(id)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            submission = nil
        }
    }

    private func applyChanges(to id: UUID) throws -> UUID {
        guard var edited = store.environment(id), var spec = edited.container else {
            throw WorkspaceError(message: String(localized: "Environment not found."))
        }
        spec.image = trimmedImage.isEmpty ? ContainerSpec.defaultImage : trimmedImage
        spec.cpus = cpus
        spec.memory = memory
        spec.skipsPermissions = permissions.skipsPermissions
        edited.name = trimmedName
        edited.symbol = appearance.symbol
        edited.tint = appearance.tint
        edited.kind = .container(spec)
        try controller.update(edited)
        return id
    }

    private func createEnvironment() throws -> UUID {
        try controller.add(name: trimmedName, symbol: appearance.symbol, tint: appearance.tint, image: trimmedImage,
                           cpus: cpus, memory: memory, skipsPermissions: permissions.skipsPermissions, template: template).id
    }
}

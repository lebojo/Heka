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
    @State private var createdID: UUID?
    @State private var submission: Task<Void, Never>?
    @State private var error: String?

    @FocusState private var focused: Bool

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedImage: String { image.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isSubmitting: Bool { submission != nil }
    private var isDuplicate: Bool {
        createdID == nil && store.allEnvironments.contains { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }
    private var operation: EnvironmentOperation? { createdID.flatMap { controller.operations[$0] } }
    private var canSubmit: Bool {
        guard !isSubmitting, store.availability?.isReady == true, !store.isReadOnly else { return false }
        return createdID != nil || (!trimmedName.isEmpty && !isDuplicate && (trimmedImage.isEmpty || ContainerArguments.isValidImage(trimmedImage)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label {
                Text("New Environment")
            } icon: {
                Image(systemName: appearance.displaySymbol.systemName).foregroundStyle(appearance.color)
            }
            .font(Font.sheetTitle)
            Text("An environment is like another computer: a Linux container with its own projects, tools, agents and sign-ins. Its home folder stays on this Mac.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Name").font(Font.label)
                    TextField("Work", text: $name)
                        .textFieldStyle(.roundedBorder).focused($focused)
                        .onSubmit { submit() }
                    if isDuplicate {
                        Text("An environment with this name already exists.")
                            .font(.caption).foregroundStyle(Color.danger)
                    }
                }
                SidebarAppearancePicker(appearance: $appearance)
                EnvironmentImageField(image: $image)
                EnvironmentResourceFields(cpus: $cpus, memory: $memory, permissions: $permissions)
            }
            .disabled(isSubmitting || createdID != nil)
            if let operation {
                EnvironmentOperationProgress(operation: operation)
            } else if let error {
                Text(error)
                    .font(Font.callout).foregroundStyle(Color.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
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
        .onAppear { focused = true }
    }

    private func submit() {
        guard canSubmit else { return }
        error = nil
        submission = Task {
            do {
                let id = try createdID ?? createEnvironment()
                createdID = id
                try await controller.start(id)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            submission = nil
        }
    }

    private func createEnvironment() throws -> UUID {
        try controller.add(name: trimmedName, symbol: appearance.symbol, tint: appearance.tint, image: trimmedImage,
                           cpus: cpus, memory: memory, skipsPermissions: permissions.skipsPermissions).id
    }
}

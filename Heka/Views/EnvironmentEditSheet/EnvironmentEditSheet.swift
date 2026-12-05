import SwiftUI

struct EnvironmentEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    @State private var name: String
    @State private var appearance: SidebarAppearance
    @State private var cpus: Int?
    @State private var memory: String?
    @State private var permissions: EnvironmentPermissionOverride
    @State private var variables: [EnvironmentVariableDraft]
    @State private var error: String?

    let environment: HekaEnvironment

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDuplicate: Bool {
        store.allEnvironments.contains { $0.id != environment.id && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }
    private var canSave: Bool {
        !trimmedName.isEmpty && !isDuplicate && !store.isReadOnly
            && variables.allSatisfy(\.isValid) && !EnvironmentVariableDraft.hasDuplicateNames(variables)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label {
                Text("Edit “\(environment.name)”")
            } icon: {
                Image(systemName: appearance.displaySymbol.systemName).foregroundStyle(appearance.color)
            }
            .font(Font.sheetTitle)
            NameField(name: $name, placeholder: "Work", isDuplicate: isDuplicate,
                      duplicateMessage: "An environment with this name already exists.")
            SidebarAppearancePicker(appearance: $appearance)
            EnvironmentResourceFields(cpus: $cpus, memory: $memory, permissions: $permissions)
            EnvironmentVariablesField(drafts: $variables)
            Text("Changes to CPUs, memory and variables apply after a restart, which stops the environment’s terminals.")
                .font(.caption).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error)
                    .font(Font.callout).foregroundStyle(Color.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Spacing.s) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
    }

    init(environment: HekaEnvironment) {
        self.environment = environment
        let spec = environment.container
        _name = State(initialValue: environment.name)
        _appearance = State(initialValue: SidebarAppearance(kind: .project, symbol: environment.displaySymbol, tint: environment.tint))
        _cpus = State(initialValue: spec?.cpus)
        _memory = State(initialValue: spec?.memory)
        _permissions = State(initialValue: EnvironmentPermissionOverride(spec?.skipsPermissions))
        _variables = State(initialValue: EnvironmentVariableDraft.drafts(from: spec?.variables ?? [:]))
    }

    private func save() {
        guard canSave, var spec = environment.container else { return }
        spec.cpus = cpus
        spec.memory = memory
        spec.skipsPermissions = permissions.skipsPermissions
        spec.variables = EnvironmentVariableDraft.variables(from: variables)
        var edited = environment
        edited.name = trimmedName
        edited.symbol = appearance.symbol
        edited.tint = appearance.tint
        edited.kind = .container(spec)
        do {
            try controller.update(edited)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

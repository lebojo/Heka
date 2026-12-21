#if os(macOS)
import SwiftUI

struct WorkspaceEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EnvironmentStore.self) private var store
    @Environment(WorkspaceSlide.self) private var slide

    @State private var name: String
    @State private var environmentID: UUID
    @State private var appearance: SidebarAppearance
    @State private var error: String?

    let workspace: HekaWorkspace?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDuplicate: Bool {
        store.workspaces.contains { $0.id != workspace?.id && $0.environmentID == environmentID && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }
    private var title: LocalizedStringKey {
        guard let workspace else { return "Create Workspace" }
        return "Edit “\(workspace.name)”"
    }
    private var canSave: Bool { !trimmedName.isEmpty && !isDuplicate && !store.isReadOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: title, systemImage: appearance.displaySymbol.systemName, tint: appearance.color)
            Text("A workspace is a separate set of projects, folders and terminals inside an environment. The environment is chosen now and can’t change afterwards.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            NameField(name: $name, placeholder: "Personal", isDuplicate: isDuplicate,
                      duplicateMessage: "A workspace with this name already exists in this environment.")
                .onSubmit { save() }
            if let workspace {
                LabeledContent("Environment", value: store.environment(workspace.environmentID)?.name ?? "")
            } else {
                Picker("Environment", selection: $environmentID) {
                    ForEach(store.allEnvironments) { environment in
                        Label(environment.name, systemImage: environment.displaySymbol.systemName).tag(environment.id)
                    }
                }
            }
            SidebarAppearancePicker(appearance: $appearance)
            if let message = error ?? store.loadError {
                ErrorMessage(text: message)
            }
            HStack(spacing: Spacing.s) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(workspace == nil ? "Create" : "Save") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
    }

    init(workspace: HekaWorkspace? = nil, environmentID: UUID = HekaEnvironment.mainID) {
        self.workspace = workspace
        _name = State(initialValue: workspace?.name ?? "")
        _environmentID = State(initialValue: workspace?.environmentID ?? environmentID)
        _appearance = State(initialValue: SidebarAppearance(kind: .project, symbol: workspace == nil ? .briefcase : workspace?.symbol, tint: workspace?.tint))
    }

    private func save() {
        guard canSave else { return }
        do {
            if var edited = workspace {
                edited.name = trimmedName
                edited.symbol = appearance.symbol
                edited.tint = appearance.tint
                try store.update(edited)
            } else {
                let created = HekaWorkspace(name: trimmedName, symbol: appearance.symbol, tint: appearance.tint, environmentID: environmentID)
                try store.add(created)
                slide.go(to: created.id, in: store)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
#endif

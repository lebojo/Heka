#if os(macOS)
import SwiftUI

struct LocalWorkspaceEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EnvironmentStore.self) private var store
    @Environment(WorkspaceSlide.self) private var slide

    @State private var name: String
    @State private var appearance: SidebarAppearance
    @State private var error: String?

    let environment: HekaEnvironment?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDuplicate: Bool {
        store.allEnvironments.contains { $0.id != environment?.id && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }
    private var title: LocalizedStringKey {
        guard let environment else { return "Create Workspace" }
        return "Edit “\(environment.name)”"
    }
    private var canSave: Bool { !trimmedName.isEmpty && !isDuplicate && !store.isReadOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: title, systemImage: appearance.displaySymbol.systemName, tint: appearance.color)
            Text("A workspace is a separate set of projects, folders and terminals on This Mac. It uses the same tools, agents and sign-ins, with nothing to install.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            NameField(name: $name, placeholder: "Personal", isDuplicate: isDuplicate,
                      duplicateMessage: "A workspace with this name already exists.")
                .onSubmit { save() }
            SidebarAppearancePicker(appearance: $appearance)
            if let message = error ?? store.loadError {
                ErrorMessage(text: message)
            }
            HStack(spacing: Spacing.s) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(environment == nil ? "Create" : "Save") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSave)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
    }

    init(environment: HekaEnvironment? = nil) {
        self.environment = environment
        _name = State(initialValue: environment?.name ?? "")
        _appearance = State(initialValue: SidebarAppearance(kind: .project, symbol: environment?.displaySymbol ?? .briefcase, tint: environment?.tint))
    }

    private func save() {
        guard canSave else { return }
        do {
            if var edited = environment {
                edited.name = trimmedName
                edited.symbol = appearance.symbol
                edited.tint = appearance.tint
                try store.update(edited)
            } else {
                let created = HekaEnvironment(localNamed: trimmedName, symbol: appearance.symbol, tint: appearance.tint)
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

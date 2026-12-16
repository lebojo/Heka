import SwiftUI

struct SSHEnvironmentEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    @State private var name: String
    @State private var appearance: SidebarAppearance
    @State private var destination: String
    @State private var portText: String
    @State private var createdID: UUID?
    @State private var submission: Task<Void, Never>?
    @State private var error: String?

    let editing: HekaEnvironment?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var port: Int? { Int(portText.trimmingCharacters(in: .whitespaces)) }
    private var isSubmitting: Bool { submission != nil }
    private var environmentID: UUID? { editing?.id ?? createdID }
    private var isDuplicate: Bool {
        store.allEnvironments.contains { $0.id != environmentID && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }
    private var addressProblem: String? {
        if !portText.trimmingCharacters(in: .whitespaces).isEmpty, port == nil { return SSHDestination.Problem.invalidPort.message }
        guard !destination.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return SSHDestination.problem(destination: destination, port: port)?.message
    }
    private var connectedFacts: SSHHostFacts? { environmentID.flatMap { controller.ssh.status(of: $0).facts } }
    private var canSubmit: Bool {
        !isSubmitting && !store.isReadOnly && !trimmedName.isEmpty && !isDuplicate && addressProblem == nil
            && !destination.trimmingCharacters(in: .whitespaces).isEmpty
    }
    private var primaryTitle: LocalizedStringKey {
        if editing != nil { return "Save" }
        if connectedFacts != nil { return "Done" }
        return createdID == nil ? "Create and Connect" : "Try Again"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: editing == nil ? "New SSH Host" : "Edit “\(editing?.name ?? "")”", systemImage: appearance.displaySymbol.systemName,
                        tint: appearance.color)
            Text("An SSH host is another computer that Heka reaches with the system’s ssh, your keys, your SSH agent and ~/.ssh/config. Heka never asks for, types or stores a password or passphrase. Terminals open on the host. Projects, Git, files and Chat aren’t available on SSH hosts yet.")
                .font(Font.callout).foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Group {
                NameField(name: $name, placeholder: "Build Server", isDuplicate: isDuplicate,
                          duplicateMessage: "An environment with this name already exists.")
                SidebarAppearancePicker(appearance: $appearance)
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Host").font(Font.label)
                    TextField("user@host, or a Host alias from ~/.ssh/config", text: $destination)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                    TextField("Port (optional)", text: $portText)
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 160)
                    if let addressProblem {
                        Text(addressProblem).font(.caption).foregroundStyle(Color.danger)
                    }
                }
            }
            .onSubmit { submit() }
            .disabled(isSubmitting)
            if let environmentID {
                SSHConnectionStatusView(environmentID: environmentID)
            }
            if let error {
                ErrorMessage(text: error)
            }
            HStack(spacing: Spacing.s) {
                Button(isSubmitting ? "Stop" : "Cancel") {
                    if isSubmitting { submission?.cancel(); environmentID.map(controller.cancelOperation) } else { dismiss() }
                }
                .keyboardShortcut(.cancelAction)
                Button(primaryTitle) { submit() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(!canSubmit)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
        .interactiveDismissDisabled(isSubmitting)
    }

    init(editing: HekaEnvironment? = nil) {
        self.editing = editing
        let spec = editing?.ssh
        _name = State(initialValue: editing?.name ?? "")
        _appearance = State(initialValue: SidebarAppearance(kind: .project, symbol: editing?.displaySymbol ?? .server, tint: editing?.tint))
        _destination = State(initialValue: spec?.destination ?? "")
        _portText = State(initialValue: spec?.port.map(String.init) ?? "")
    }

    private func submit() {
        guard canSubmit else { return }
        if connectedFacts != nil, editing == nil {
            dismiss()
            return
        }
        error = nil
        submission = Task {
            await perform()
            submission = nil
        }
    }

    private func perform() async {
        let id: UUID
        do {
            if let editing {
                try save(editing)
                dismiss()
                return
            }
            id = try createdID.map(applyChanges) ?? create()
        } catch {
            self.error = error.localizedDescription
            return
        }
        createdID = id
        do {
            try await controller.start(id)
        } catch {
            return
        }
        if controller.ssh.status(of: id).facts?.warnings.isEmpty == true { dismiss() }
    }

    private func create() throws -> UUID {
        try controller.addSSH(name: trimmedName, symbol: appearance.symbol, tint: appearance.tint, destination: destination, port: port).id
    }

    private func applyChanges(to id: UUID) throws -> UUID {
        guard let existing = store.environment(id) else { throw WorkspaceError(message: String(localized: "Environment not found.")) }
        try save(existing)
        return id
    }

    private func save(_ environment: HekaEnvironment) throws {
        var edited = environment
        edited.name = trimmedName
        edited.symbol = appearance.symbol
        edited.tint = appearance.tint
        edited.kind = .ssh(SSHSpec(destination: destination.trimmingCharacters(in: .whitespacesAndNewlines), port: port))
        try controller.update(edited)
    }
}

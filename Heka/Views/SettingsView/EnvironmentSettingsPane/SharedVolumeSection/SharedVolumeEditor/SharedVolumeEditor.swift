import SwiftUI

struct SharedVolumeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    @State private var name: String
    @State private var usesManagedFolder: Bool
    @State private var folder: URL?
    @State private var access: [UUID: SharedVolumeAccess]
    @State private var error: String?

    let volume: SharedVolume?

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isNameValid: Bool { SharedVolume.isValidName(trimmedName) }
    private var isDuplicate: Bool {
        store.sharedVolumes.contains { $0.id != volume?.id && $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
    }
    private var isNameLocked: Bool { volume?.isManaged == true }
    private var source: SharedVolumeSource? {
        if usesManagedFolder { return .managed }
        return folder.map(SharedVolumeSource.folder)
    }
    private var hasFolder: Bool { volume != nil || source != nil }
    private var title: LocalizedStringKey {
        guard let volume else { return "New Shared Volume" }
        return "Edit “\(volume.name)”"
    }
    private var canSave: Bool { isNameValid && !isDuplicate && hasFolder && !store.isReadOnly }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            SheetHeader(title: title, systemImage: "externaldrive", tint: Color.textSecondary)
            VStack(alignment: .leading, spacing: Spacing.xs) {
                NameField(name: $name, placeholder: "Documents", isDuplicate: isDuplicate,
                          duplicateMessage: "A shared volume with this name already exists.")
                    .disabled(isNameLocked)
                if !trimmedName.isEmpty && !isNameValid {
                    Text("A name can’t contain “/”, “,” or “:”.")
                        .font(.caption).foregroundStyle(Color.danger)
                }
                Text("Opens at \(SharedVolume.mountRoot)/\(trimmedName.isEmpty ? "…" : trimmedName) in each environment.")
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .textSelection(.enabled)
            }
            SharedVolumeFolderField(usesManagedFolder: $usesManagedFolder, folder: $folder, name: trimmedName, isExisting: volume != nil)
            SharedVolumeAccessList(access: $access)
            Text("Environments whose access changed show “Restart to apply”.")
                .font(.caption).foregroundStyle(Color.textSecondary)
            if let error {
                ErrorMessage(text: error)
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

    init(volume: SharedVolume?) {
        self.volume = volume
        _name = State(initialValue: volume?.name ?? "")
        _usesManagedFolder = State(initialValue: true)
        _folder = State(initialValue: volume.map { URL(fileURLWithPath: $0.hostPath) })
        _access = State(initialValue: volume?.access ?? [:])
    }

    private func save() {
        guard canSave else { return }
        do {
            if var edited = volume {
                edited.name = trimmedName
                edited.access = access
                try store.update(edited)
            } else if let source {
                try controller.addSharedVolume(named: trimmedName, source: source, access: access)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

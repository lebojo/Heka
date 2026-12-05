import SwiftUI
import AppKit

struct SharedVolumeFolderField: View {
    @Environment(EnvironmentController.self) private var controller

    @State private var error: String?

    @Binding var usesManagedFolder: Bool
    @Binding var folder: URL?

    let name: String
    let isExisting: Bool

    private var managedPath: String {
        SharedVolumeFolders.managedFolder(named: name.isEmpty ? "…" : name, in: controller.applicationDirectory).path.abbreviatingHome
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text("Folder").font(Font.label)
            if isExisting {
                Text((folder?.path ?? "").abbreviatingHome)
                    .font(.code).textSelection(.enabled)
            } else {
                Picker("Folder", selection: $usesManagedFolder) {
                    Text("Create in Heka’s folder").tag(true)
                    Text("Choose Folder…").tag(false)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if usesManagedFolder {
                    Text(managedPath)
                        .font(.code).foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                } else {
                    HStack(spacing: Spacing.s) {
                        Text(folder?.path.abbreviatingHome ?? String(localized: "No folder chosen"))
                            .font(.code).foregroundStyle(Color.textSecondary)
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Choose…") { choose() }
                    }
                }
            }
            if let error {
                Text(error)
                    .font(.caption).foregroundStyle(Color.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try SharedVolumeFolders.validate(url, applicationDirectory: controller.applicationDirectory)
            folder = url
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

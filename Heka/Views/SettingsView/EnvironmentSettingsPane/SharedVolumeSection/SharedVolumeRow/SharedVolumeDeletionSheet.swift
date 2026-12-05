import SwiftUI

struct SharedVolumeDeletionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(EnvironmentController.self) private var controller

    @State private var error: String?

    let volume: SharedVolume

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Label {
                Text("Delete “\(volume.name)”?")
            } icon: {
                Image(systemName: "trash").foregroundStyle(Color.danger)
            }
            .font(Font.sheetTitle)
            if volume.isManaged {
                Text("The volume disappears from every environment and its folder moves to the Trash: \(volume.hostPath.abbreviatingHome)")
                    .font(Font.callout).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("The volume disappears from every environment. Your folder stays where it is: \(volume.hostPath.abbreviatingHome)")
                    .font(Font.callout).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error {
                Text(error)
                    .font(Font.callout).foregroundStyle(Color.danger)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Spacing.s) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(volume.isManaged ? "Move to Trash" : "Delete Volume", role: .destructive) { delete() }
                    .buttonStyle(.borderedProminent).tint(Color.danger)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(Spacing.xxl).modifier(EditorSheetFrame())
    }

    private func delete() {
        do {
            try controller.deleteSharedVolume(volume.id)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

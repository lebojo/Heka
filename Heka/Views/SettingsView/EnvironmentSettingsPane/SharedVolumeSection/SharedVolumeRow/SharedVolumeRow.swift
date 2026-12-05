import SwiftUI
import AppKit

struct SharedVolumeRow: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    @State private var isEditing = false
    @State private var confirmsDeletion = false

    let volume: SharedVolume

    private var path: String { volume.hostPath.abbreviatingHome }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "externaldrive")
                .font(Font.xl)
                .foregroundStyle(Color.textSecondary)
                .frame(width: IconSize.l)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(volume.name)
                Text(path)
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(path)
                Text(volume.accessSummary(in: store.allEnvironments))
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                if controller.unmountableVolumes.contains(volume.id) {
                    Text("Not mounted: this folder can no longer be shared.")
                        .font(.caption).foregroundStyle(Color.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button("Edit…") { isEditing = true }
                .disabled(store.isReadOnly)
            Menu {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: volume.hostPath)]) }
                Divider()
                Button("Delete…", role: .destructive) { confirmsDeletion = true }
                    .disabled(store.isReadOnly)
            } label: {
                Label("More Actions", systemImage: "ellipsis.circle")
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More Actions")
        }
        .sheet(isPresented: $isEditing) { SharedVolumeEditor(volume: volume) }
        .sheet(isPresented: $confirmsDeletion) { SharedVolumeDeletionSheet(volume: volume) }
    }
}

import SwiftUI
import AppKit

struct EnvironmentRowActions: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    @State private var confirmsDeletion = false
    @State private var isEditing = false

    let environment: HekaEnvironment

    private var isRunning: Bool { store.state(of: environment.id).isRunning }
    private var canChangeState: Bool { store.availability?.isReady == true && !controller.isWorking(environment.id) }

    var body: some View {
        HStack(spacing: Spacing.s) {
            if isRunning {
                Button("Stop") { Task { try? await controller.stop(environment.id) } }
                    .disabled(!canChangeState)
            } else {
                Button("Start") { Task { try? await controller.start(environment.id) } }
                    .disabled(!canChangeState)
            }
            Menu {
                Button("Edit…") { isEditing = true }
                    .disabled(store.isReadOnly)
                Button("Restart") { Task { try? await controller.restart(environment.id) } }
                    .disabled(!canChangeState || !isRunning)
                Button("Show Home in Finder") { showHome() }
                Divider()
                Button("Delete…", role: .destructive) { confirmsDeletion = true }
                    .disabled(controller.isWorking(environment.id) || store.isReadOnly)
            } label: {
                Label("More Actions", systemImage: "ellipsis.circle")
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More Actions")
        }
        .sheet(isPresented: $isEditing) { EnvironmentEditSheet(environment: environment) }
        .sheet(isPresented: $confirmsDeletion) { EnvironmentDeletionSheet(environment: environment) }
    }

    private func showHome() {
        let home = controller.homeFolder(for: environment.id)
        if !FileManager.default.fileExists(atPath: home.path) {
            try? EnvironmentDisk.prepareHome(for: environment.id, in: controller.applicationDirectory)
        }
        NSWorkspace.shared.activateFileViewerSelecting([home])
    }
}

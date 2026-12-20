import SwiftUI

struct EnvironmentRowActions: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(EnvironmentController.self) private var controller

    @State private var confirmsDeletion = false
    @State private var isEditing = false
    @State private var failure: String?

    let environment: HekaEnvironment

    private var isRunning: Bool { store.state(of: environment.id).isRunning }
    private var failureIsPresented: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }
    private var canChangeState: Bool {
        store.availability?.isReady == true && !controller.isWorking(environment.id)
    }

    var body: some View {
        HStack(spacing: Spacing.s) {
            if isRunning {
                Button("Stop") { run { try await controller.stop(environment.id) } }
                    .disabled(!canChangeState)
            } else {
                Button("Start") { run { try await controller.start(environment.id) } }
                    .disabled(!canChangeState)
            }
            Menu {
                Button("Edit…") { isEditing = true }
                    .disabled(store.isReadOnly)
                Button("Restart") { run { try await controller.restart(environment.id) } }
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
        .sheet(isPresented: $isEditing) {
            EnvironmentEditSheet(environment: environment)
        }
        .sheet(isPresented: $confirmsDeletion) { EnvironmentDeletionSheet(environment: environment) }
        .alert("Couldn’t change “\(environment.name)”", isPresented: failureIsPresented) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func showHome() {
        do { try controller.showHomeInFinder(for: environment.id) }
        catch { failure = error.localizedDescription }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        Task {
            do {
                try await action()
            } catch is CancellationError {
            } catch {
                if controller.operations[environment.id]?.error == nil { failure = error.localizedDescription }
            }
        }
    }
}

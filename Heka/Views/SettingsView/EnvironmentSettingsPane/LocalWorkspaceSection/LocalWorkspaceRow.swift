#if os(macOS)
import SwiftUI

struct LocalWorkspaceRow: View {
    @Environment(EnvironmentStore.self) private var store
    @Environment(WorkspaceStore.self) private var workspace

    @State private var isEditing = false
    @State private var confirmsDeletion = false
    @State private var failure: String?

    let environment: HekaEnvironment

    private var failureIsPresented: Binding<Bool> {
        Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
    }

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: environment.displaySymbol.systemName)
                .font(Font.xl)
                .foregroundStyle(environment.tint?.color ?? Color.textSecondary)
                .frame(width: IconSize.l)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(environment.name)
                Text("\(workspace.projects(inEnvironment: environment.id).count) projects")
                    .font(.caption).foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                Button("Edit…") { isEditing = true }
                    .disabled(store.isReadOnly)
                Button("Move Up") { move(by: -1) }
                Button("Move Down") { move(by: 1) }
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
        .sheet(isPresented: $isEditing) { LocalWorkspaceEditor(environment: environment) }
        .sheet(isPresented: $confirmsDeletion) { LocalWorkspaceDeletionSheet(environment: environment) }
        .alert("Couldn’t change “\(environment.name)”", isPresented: failureIsPresented) {
            Button("OK") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func move(by offset: Int) {
        let all = store.environments
        let locals = store.localWorkspaces
        guard let from = all.firstIndex(where: { $0.id == environment.id }),
              let position = locals.firstIndex(where: { $0.id == environment.id }), locals.indices.contains(position + offset),
              let to = all.firstIndex(where: { $0.id == locals[position + offset].id }) else { return }
        do { try store.move(environment.id, by: to - from) }
        catch { failure = error.localizedDescription }
    }
}
#endif

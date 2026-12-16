#if os(iOS)
import SwiftUI

struct GitCommitBar: View {
    @Environment(InspectorStore.self) private var model
    @Environment(\.inspectedWorktree) private var worktree

    @State private var isCommitting = false

    let root: String
    let hasStagedChanges: Bool
    let hasChanges: Bool
    let push: GitAction?
    let republish: GitAction?
    let upstreamIsGone: Bool
    let source: any InspectorSource

    private var failureIsShown: Binding<Bool> {
        Binding(get: { model.actionFailure != nil && !isCommitting }, set: { if !$0 { model.actionFailure = nil } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                Button("Commit…", systemImage: "checkmark") { isCommitting = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(!hasStagedChanges || model.pendingAction != nil)
                if let push {
                    GitActionButton(action: push, root: root, source: source)
                        .buttonStyle(.bordered)
                        .disabled(model.pendingAction != nil)
                } else if upstreamIsGone, let republish {
                    GitActionButton(action: republish, root: root, source: source)
                        .buttonStyle(.bordered)
                        .disabled(model.pendingAction != nil)
                }
                if let pending = model.pendingAction {
                    ProgressView().controlSize(.small)
                    Text(pending.title).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(1)
                    Button("Stop", action: model.cancelActions).buttonStyle(.borderless)
                }
            }
            if upstreamIsGone {
                Text("The remote branch was deleted").font(.caption).foregroundStyle(Color.textSecondary)
            }
            if !hasStagedChanges {
                Text("Stage changes to commit them.").font(.caption).foregroundStyle(Color.textSecondary)
            }
            if source.canRunAgents {
                Button {
                    if let worktree { source.runAgent(.commit, name: String(localized: "Commits"), in: worktree) }
                } label: {
                    Label("Generate Commits with AI", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .disabled(worktree == nil || !hasChanges || model.pendingAction != nil || source.isRunningAgent)
            }
        }
        .controlSize(.small)
        .font(.callout)
        .sheet(isPresented: $isCommitting) { GitCommitSheet(root: root, source: source) }
        .alert("Git Action Failed", isPresented: failureIsShown) {
            Button("OK") { model.actionFailure = nil }
        } message: {
            if let failure = model.actionFailure { Text(failure.message) }
        }
    }
}
#endif

#if os(iOS)
import SwiftUI

struct GitCommitSheet: View {
    @Environment(InspectorStore.self) private var model
    @Environment(\.dismiss) private var dismiss

    let root: String
    let source: any InspectorSource

    private var commit: GitAction? {
        GitAction.commit(title: model.commitTitle, description: model.commitMessage)
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    TextField("Commit Title", text: $model.commitTitle)
                    TextField("Description", text: $model.commitMessage, axis: .vertical).lineLimit(3...8)
                } footer: {
                    if commit == nil { Text("Enter a commit title.") }
                }
                if let failure = model.actionFailure {
                    Section { GitActionFailureNotice(message: failure.message) }
                }
            }
            .disabled(model.pendingAction != nil)
            .navigationTitle("Commit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if model.pendingAction == nil {
                        Button("Cancel") { dismiss() }
                    } else {
                        Button("Stop", action: model.cancelActions)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if model.pendingAction == nil {
                        Button("Commit", action: commitChanges).disabled(commit == nil)
                    } else {
                        ProgressView()
                    }
                }
            }
            .interactiveDismissDisabled(model.pendingAction != nil)
        }
    }

    private func commitChanges() {
        guard let commit, model.pendingAction == nil else { return }
        Task {
            guard await model.perform(commit, at: root, with: source) else { return }
            if GitAction.commit(title: model.commitTitle, description: model.commitMessage) == commit {
                model.commitTitle = ""
                model.commitMessage = ""
            }
            dismiss()
        }
    }
}
#endif

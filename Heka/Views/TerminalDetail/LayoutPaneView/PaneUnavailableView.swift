import SwiftUI

struct PaneUnavailableView: View {
    let phase: PanePhase
    let content: PaneContent
    let retry: () -> Void

    private var emptyDescription: LocalizedStringKey {
        guard case .diff(let diff) = content else { return "" }
        return diff.isStaged ? "\(diff.path) has no staged changes." : "\(diff.path) has no unstaged changes."
    }

    private var failureTitle: LocalizedStringKey {
        if case .diff = content { "Diff Unavailable" } else { "File Unavailable" }
    }

    var body: some View {
        switch phase {
        case .loading, .shown:
            ProgressView("Loading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .empty:
            ContentUnavailableView("No Changes", systemImage: "checkmark.circle", description: Text(emptyDescription))
        case .failed(let message):
            ContentUnavailableView {
                Label(failureTitle, systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: "\(content.path ?? "")\n\(message)")
            } actions: {
                Button("Try Again", action: retry)
            }
        }
    }
}

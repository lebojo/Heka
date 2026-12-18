#if os(macOS)
import SwiftUI

struct RemovalConfirmationDialog: View {
    @Environment(DiffNotes.self) private var diffNotes: DiffNotes?
    @Environment(SettingsStore.self) private var settings
    @Environment(WorkspaceStore.self) private var store
    @Environment(WorkspacePresentation.self) private var presentation

    let prompt: RemovalPrompt?
    let skipsConfirmation: Bool

    private var branch: String? { prompt?.deletableBranch }

    private var message: String {
        guard let prompt else { return "" }
        let text = String(localized: prompt.removal.message(deletableBranch: branch))
        let lost = diffNotes?.count(lostBy: prompt.removal) ?? 0
        return lost == 0 ? text : text + " " + String(localized: "\(lost) diff notes that no agent has received will be lost.")
    }

    var body: some View {
        Color.clear.confirmationDialog(prompt?.removal.title ?? "", isPresented: Bindable(presentation)[presenting: prompt], titleVisibility: .visible) {
            Button(role: .destructive) { confirm(.keep) } label: { Text(prompt?.removal.confirmation(deletableBranch: branch) ?? "") }
            if branch != nil {
                Button("Delete Worktree and Branch", role: .destructive) { confirm(.merged(confirmed: branch)) }
            }
        } message: { Text(message) }
    }

    private func confirm(_ branchRemoval: BranchRemoval) {
        guard let removal = presentation.removal else { return }
        if skipsConfirmation, (diffNotes?.count(lostBy: removal) ?? 0) == 0 { settings.confirmations.skip(removal) }
        store.remove(removal, branch: branchRemoval)
        presentation.removal = nil
    }
}
#endif

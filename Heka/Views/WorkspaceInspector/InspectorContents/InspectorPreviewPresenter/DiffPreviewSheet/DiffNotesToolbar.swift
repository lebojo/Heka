#if os(macOS)
import SwiftUI

struct DiffNotesToolbar: View {
    @Environment(SettingsStore.self) private var settings

    @State private var isListing = false

    @Bindable var notes: DiffNotes

    let worktree: InspectedWorktree
    let preview: DiffPreview
    let source: any InspectorSource

    private var count: Int {
        notes[worktree].count
    }

    var body: some View {
        Button("\(count) notes", systemImage: "text.bubble") { isListing.toggle() }
            .disabled(count == 0)
            .help(count == 0 ? "Hover a line and click + to leave a note for an agent" : "List the notes you left in this worktree")
            .popover(isPresented: $isListing) {
                DiffNotesList(notes: notes, worktree: worktree) {
                    isListing = false
                    openSend()
                }
            }
            .task(id: preview.diff.id) {
                notes.reanchor(in: worktree, path: preview.diff.path, sections: preview.diff.sections, covering: preview.covered)
            }
            .onDisappear { notes.commitDraft() }
            .sheet(isPresented: Binding(get: { notes.fix != nil && notes.fixWorktree == worktree }, set: { if !$0 { notes.fix = nil } })) {
                if let draft = Binding($notes.fix) {
                    ReviewFixSheet(draft: draft, source: source, stopPreparing: {}, onSent: sent, onClose: { notes.fix = nil })
                }
            }
    }

    private func openSend() {
        notes.commitDraft()
        let pending = notes[worktree].ordered
        guard !pending.isEmpty else { return }
        let running = source.runningAgent(in: worktree)
        notes.fixWorktree = worktree
        notes.fix = ReviewFixDraft(notes: pending, template: settings.prompts.diffNotes, launch: settings.agentLaunch.running(running?.agent, custom: settings.customAgents),
                                   destination: running == nil ? .newTerminal : .runningAgent)
    }

    private func sent() {
        notes.remove(Set(notes[worktree].ordered.map(\.id)), in: worktree)
        notes.fix = nil
    }
}
#endif

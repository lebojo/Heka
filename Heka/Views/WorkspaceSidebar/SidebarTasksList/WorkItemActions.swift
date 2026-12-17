#if os(macOS)
import AppKit
import SwiftUI

struct WorkItemActions: View {
    @Environment(\.openURL) private var openURL
    @Environment(WorkspaceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(WorkItemStore.self) private var work

    let item: WorkItem
    let projectID: UUID?

    private var worktree: (projectID: UUID, worktreeID: UUID)? {
        WorkItemBranch.existingWorktree(for: item, remembered: settings.tasks.startedWork(for: item.id), in: store.projects.filter { projectID == nil || $0.id == projectID })
    }

    var body: some View {
        if let worktree {
            Button("Open Worktree", systemImage: "arrow.triangle.branch") {
                store.openWorktree(worktree.worktreeID, of: worktree.projectID)
            }
        } else {
            Button("Start Work…", systemImage: "play") {
                work.start = WorkItemStart(item: item, projectID: projectID)
            }
            .disabled(store.isReadOnly)
        }
        Divider()
        Button("Open in Browser", systemImage: "safari") { openURL(item.url) }
        Button("Copy Link", systemImage: "link") { copy(item.url.absoluteString) }
        Button("Copy Branch Name", systemImage: "arrow.triangle.branch") { copy(WorkItemBranch.proposal(for: item, existing: [])) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
#endif

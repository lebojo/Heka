#if os(macOS)
import SwiftUI

struct SidebarPageContent: View {
    @Environment(WorkspaceStore.self) private var store

    @State private var isDropTargeted = false

    let workspaceID: UUID
    let page: SidebarPage
    let query: String

    var body: some View {
        switch page {
        case .projects:
            let result = SidebarFilterInput(folders: store.folders, projects: store.projects, query: query, environmentID: workspaceID).filtered()
            SidebarRevealReader(content: SidebarProjectList(workspaceID: workspaceID, result: result, query: query))
                .overlay { SidebarEmptyState(workspaceID: workspaceID, result: result, query: query) }
                .overlay { if isDropTargeted { DropTargetHighlight() } }
                .dropDestination(for: URL.self) { urls, _ in
                    store.acceptDroppedFolders(urls)
                } isTargeted: { isDropTargeted = $0 && store.canImport }
        case .workInProgress:
            VStack(spacing: 0) {
                SidebarTerminalCount(workspaceID: workspaceID)
                SidebarWorkInProgressList(groups: store.workInProgress(in: workspaceID), query: query)
            }
        case .tasks:
            if workspaceID == store.activeWorkspaceID { SidebarTasksList(query: query) } else { Color.clear }
        }
    }
}
#endif

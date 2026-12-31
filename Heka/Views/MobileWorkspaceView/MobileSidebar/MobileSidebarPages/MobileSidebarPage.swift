import SwiftUI

struct MobileSidebarPage: View {
    @Environment(SidebarStore.self) private var store

    @Binding var settingsVisible: Bool

    let workspaceID: UUID
    let page: SidebarPage
    let query: String

    private var isActive: Bool { workspaceID == store.activeWorkspaceID }

    var body: some View {
        if let workspace = store.workspace(in: workspaceID), isActive || page == .projects {
            let result = SidebarFilterInput(folders: workspace.folders, projects: workspace.projects,
                                            query: page == .projects ? query : "", environmentID: workspaceID).filtered()
            Group {
                switch page {
                case .projects: SidebarProjectList(workspaceID: workspaceID, result: result, query: query)
                case .workInProgress: SidebarWorkInProgressList(groups: store.workInProgress, query: query)
                }
            }
            .overlay {
                MobileSidebarPlaceholder(settingsVisible: $settingsVisible,
                                         isEmpty: workspace.projects.isEmpty && workspace.folders.isEmpty,
                                         isConnected: store.isConnected,
                                         hasNoResults: page == .projects && result.groups.isEmpty && result.ungrouped.isEmpty, search: query)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

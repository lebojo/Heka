import SwiftUI

struct MobileSidebarPage: View {
    @Environment(SidebarStore.self) private var store

    let page: SidebarPage
    let result: SidebarFilterResult
    let query: String

    var body: some View {
        switch page {
        case .projects: SidebarProjectList(workspaceID: store.activeWorkspaceID, result: result, query: query)
        case .workInProgress: SidebarWorkInProgressList(groups: store.workInProgress, query: query)
        }
    }
}

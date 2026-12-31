#if os(macOS)
import SwiftUI

struct SidebarPages: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(SidebarPager.self) private var pager

    let page: SidebarPage
    let query: String

    private var workspaceIDs: [UUID] {
        [store.activeWorkspaceID] + [pager.incoming].compactMap { $0 }.filter { $0 != store.activeWorkspaceID }
    }

    var body: some View {
        ZStack {
            ForEach(workspaceIDs, id: \.self) { id in
                SidebarPageContent(workspaceID: id, page: page, query: query)
                    .modifier(PagerLayer(isIncoming: id == pager.incoming))
                    .environment(\.previewedCollapsed, previewedCollapsed(in: id))
            }
        }
    }

    private func previewedCollapsed(in id: UUID) -> Set<UUID>? {
        id == store.activeWorkspaceID ? nil : store.environmentViews[id]?.collapsed ?? []
    }
}
#endif

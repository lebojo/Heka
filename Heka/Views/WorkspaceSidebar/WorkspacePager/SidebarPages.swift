#if os(macOS)
import SwiftUI

struct SidebarPages: View {
    @Environment(WorkspaceStore.self) private var store
    @Environment(SidebarPager.self) private var pager
    @Environment(WorkItemStore.self) private var work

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
        .sheet(item: Bindable(work).start) { start in
            WorkItemStartSheet(start: start)
        }
    }

    private func previewedCollapsed(in id: UUID) -> Set<UUID>? {
        id == store.activeWorkspaceID ? nil : store.environmentViews[id]?.collapsed ?? []
    }
}
#endif

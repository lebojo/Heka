import SwiftUI

struct SidebarProjectList: View {
    @Environment(SidebarStore.self) private var store
    @Environment(WindowSelection.self) private var window

    let workspaceID: UUID
    let result: SidebarFilterResult
    let query: String

    var body: some View {
        List(selection: Bindable(window).listSelection) {
            Section {
                ForEach(result.groups) { group in
                    SidebarFolderRow(group: group, query: query)
                }
                #if os(macOS)
                .onMove(perform: store.isReadOnly ? nil : { store.reorderFolders(result.groups.map(\.id), from: $0, to: $1) })
                #endif
                ForEach(result.ungrouped) { project in
                    SidebarProjectRow(project: project, query: query, showAll: false)
                }
                #if os(macOS)
                .onMove(perform: store.isReadOnly ? nil : { store.reorderProjects(result.ungrouped.map(\.id), from: $0, to: $1) })
                #endif
            }
            #if os(macOS)
            SidebarOrphanSection(workspaceID: workspaceID, query: query)
            #endif
        }
        .listStyle(.sidebar)
    }
}

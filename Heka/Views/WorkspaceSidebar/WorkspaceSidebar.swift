import SwiftUI

struct WorkspaceSidebar: View {
    @SceneStorage("sidebarPage") private var page = SidebarPage.projects

    @Environment(WorkspaceStore.self) private var store
    @Environment(WindowSelection.self) private var window

    @State private var search = ""
    @State private var filtered = SidebarFilterResult()
    @State private var workItems = WorkItemStore()

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(page.title).font(Font.headline)
                    Spacer()
                    EnvironmentSwitcher()
                    if page == .projects { SidebarAddMenu() }
                }
                .frame(minHeight: IconSize.l)
                .padding(.horizontal, Spacing.l).padding(.top, Spacing.m)

                SearchField(text: $search, prompt: page.searchPrompt)
                    .padding(.horizontal, Spacing.l).padding(.top, Spacing.m).padding(.bottom, Spacing.l)

                SidebarPageContent(page: page, result: filtered, query: search)
                    .environment(workItems)
                    .safeAreaInset(edge: .bottom, spacing: 0) { UsageBar() }
            }
            .modifier(WorkspacePager(title: page.title))

            SidebarFooter()
        }
        .toolbar {
            ToolbarItem {
                SidebarPagePicker(page: $page)
            }

            ToolbarItem {
                FloatingTerminalButton()
            }
        }
        .onChange(of: SidebarFilterInput(folders: store.folders, projects: store.projects, query: page == .projects ? search : "", environmentID: store.activeEnvironmentID), initial: true) { _, input in
            filtered = input.filtered()
        }
        .onChange(of: window.pageRequest, initial: true) {
            guard let request = window.pageRequest else { return }
            page = request
            window.pageRequest = nil
        }
        .onChange(of: window.revealRequest?.id, initial: true) {
            guard window.revealRequest != nil else { return }
            page = .projects
            search = ""
        }
    }
}

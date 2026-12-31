import SwiftUI

struct WorkspaceSidebar: View {
    @SceneStorage("sidebarPage") private var page = SidebarPage.projects

    @Environment(WorkspaceStore.self) private var store
    @Environment(WindowSelection.self) private var window
    @Environment(WorkspacePresentation.self) private var presentation

    @State private var search = ""
    @State private var isSearching = false

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    SidebarWorkspaceTitle()
                    SidebarSearchButton(isSearching: $isSearching)
                    SidebarAddMenu()
                }
                .frame(minHeight: IconSize.l)
                .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.m)

                if isSearching {
                    SearchField(text: $search, prompt: page.searchPrompt)
                        .focused($isSearchFocused)
                        .onExitCommand { isSearching = false }
                        .onAppear { isSearchFocused = true }
                        .padding(.horizontal, Spacing.l).padding(.bottom, Spacing.l)
                }

                SidebarPages(page: page, query: search)
                    .safeAreaInset(edge: .bottom, spacing: 0) { UsageBar() }
            }
            .modifier(WorkspacePager())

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
        .onChange(of: window.revealRequest?.id, initial: true) {
            guard window.revealRequest != nil else { return }
            page = .projects
            isSearching = false
        }
        .onChange(of: presentation.sidebarFilterRequests) {
            isSearching = true
            isSearchFocused = true
        }
        .onChange(of: isSearching) { if !isSearching { search = "" } }
    }
}

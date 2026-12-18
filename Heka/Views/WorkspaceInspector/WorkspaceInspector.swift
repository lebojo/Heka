import SwiftUI

struct WorkspaceInspector: View {
    @SceneStorage("inspectorTab") private var tab: InspectorTab = .files

    @State private var previews = InspectorPreviews()

    let context: TerminalContext?
    let source: any InspectorSource

    var body: some View {
        Group {
            if let context {
                InspectorContents(context: context, tab: tab, source: source)
                    .id(context.worktree.id)
            } else {
                ContentUnavailableView("No Terminal Selected", systemImage: tab.symbol,
                                       description: Text("Open a terminal to explore its project."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(previews)
        .modifier(InspectorPreviewPresenter(previews: previews, root: context?.worktree.path, source: source))
        #if os(macOS)
        .toolbar {
            ToolbarItem { InspectorTabPicker(tab: $tab) }
        }
        #else
        .safeAreaInset(edge: .top) {
            InspectorTabPicker(tab: $tab)
                .padding(.horizontal, Spacing.m)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.s)
        }
        #endif
    }
}

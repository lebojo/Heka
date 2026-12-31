import SwiftUI

struct WorkspaceSplitView<Sidebar: View, Detail: View, Inspector: View>: View {
    #if os(macOS)
    @Environment(WindowSelection.self) private var window
    @Environment(WorkspacePresentation.self) private var presentation
    #endif

    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    @Binding var inspectorVisible: Bool

    let sidebar: Sidebar
    let detail: Detail
    let inspector: Inspector

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationTitle("Heka")
                .navigationSplitViewColumnWidth(min: Dimension.Sidebar.minWidth, ideal: Dimension.Sidebar.idealWidth,
                                                max: Dimension.Sidebar.maxWidth)
        } detail: {
            detail
                #if os(macOS)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Right Panel", systemImage: "sidebar.right") { inspectorVisible.toggle() }
                            .labelStyle(.iconOnly)
                            .help(inspectorVisible ? "Hide Right Panel" : "Show Right Panel")
                            .accessibilityLabel("Show or hide the right panel")
                    }
                }
                #endif
        }
        .navigationSplitViewStyle(.balanced)
        #if os(macOS)
        .onChange(of: window.revealRequest?.id) {
            if window.revealRequest != nil { columnVisibility = .all }
        }
        .onChange(of: presentation.sidebarFilterRequests) { columnVisibility = .all }
        #endif
        .inspector(isPresented: $inspectorVisible) {
            inspector
                .inspectorColumnWidth(min: Dimension.Inspector.minWidth, ideal: Dimension.Inspector.idealWidth,
                                      max: Dimension.Inspector.maxWidth)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }
}

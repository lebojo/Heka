import SwiftUI

struct MobileSidebarPages: View {
    @Environment(SidebarStore.self) private var store

    @State private var shownID: UUID?

    @Binding var settingsVisible: Bool

    let page: SidebarPage
    let query: String

    var body: some View {
        if store.hasSeveralEnvironments {
            GeometryReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(store.environments) { summary in
                            MobileSidebarPage(settingsVisible: $settingsVisible, workspaceID: summary.id, page: page, query: query)
                                .safeAreaInset(edge: .top, spacing: 0) {
                                    Text(summary.name)
                                        .font(.title2.bold())
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal).padding(.vertical, Spacing.s)
                                        .background(Material.bar)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                .safeAreaPadding(.top, proxy.safeAreaInsets.top)
                                .safeAreaPadding(.bottom, proxy.safeAreaInsets.bottom)
                                .containerRelativeFrame(.horizontal)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollPosition(id: $shownID)
                .scrollDisabled(!store.isConnected)
                .onScrollPhaseChange { _, phase in
                    if phase == .idle, let shownID { store.switchEnvironment(to: shownID) }
                }
                .ignoresSafeArea(.container, edges: .vertical)
            }
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: store.activeWorkspaceID, initial: true) { _, id in
                if shownID != id { shownID = id }
            }
        } else {
            MobileSidebarPage(settingsVisible: $settingsVisible, workspaceID: store.activeWorkspaceID, page: page, query: query)
        }
    }
}

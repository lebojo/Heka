#if os(macOS)
import SwiftUI

struct SidebarWorkspaceTitle: View {
    @Environment(EnvironmentStore.self) private var environments
    @Environment(SidebarPager.self) private var pager

    let showsEnvironment: Bool

    private var alignment: Alignment { showsEnvironment ? .leading : .trailing }

    var body: some View {
        ZStack(alignment: alignment) {
            EnvironmentSwitcher(showsEnvironment: showsEnvironment)
                .modifier(PagerLayer(isIncoming: false))
            if let workspace = pager.incoming.flatMap(environments.workspace) {
                EnvironmentSwitcherLabel(workspace: workspace, showsEnvironment: showsEnvironment)
                    .modifier(PagerLayer(isIncoming: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: alignment)
        .clipped()
    }
}
#endif

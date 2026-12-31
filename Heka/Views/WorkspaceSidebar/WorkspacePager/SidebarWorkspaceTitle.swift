#if os(macOS)
import SwiftUI

struct SidebarWorkspaceTitle: View {
    @Environment(EnvironmentStore.self) private var environments
    @Environment(SidebarPager.self) private var pager

    var body: some View {
        ZStack(alignment: .leading) {
            EnvironmentSwitcher()
                .modifier(PagerLayer(isIncoming: false))
            if let workspace = pager.incoming.flatMap(environments.workspace) {
                EnvironmentSwitcherLabel(workspace: workspace)
                    .modifier(PagerLayer(isIncoming: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}
#endif

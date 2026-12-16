#if os(macOS)
import SwiftUI

struct SidebarTasksList: View {
    @Environment(\.workspaceVisible) private var workspaceVisible
    @Environment(\.scenePhase) private var scenePhase
    @Environment(WorkspaceStore.self) private var store
    @Environment(SettingsStore.self) private var settings
    @Environment(WorkItemStore.self) private var work

    let query: String

    private var inputs: WorkItemStore.Inputs {
        WorkItemStore.Inputs(projects: store.projects.filter { $0.environment == store.activeEnvironmentID }, settings: settings.tasks)
    }

    var body: some View {
        List {
            ForEach(work.sections) { section in
                WorkItemSectionView(section: section, query: query)
            }
            if work.hiddenProjects > 0 {
                Text("Showing the tasks of the first \(WorkItemStore.projectCap) projects. \(work.hiddenProjects) more aren’t included.")
                    .font(Font.caption).foregroundStyle(Color.textSecondary)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) { WorkItemRefreshBar() }
        .sheet(item: Bindable(work).start) { start in
            WorkItemStartSheet(start: start)
        }
        .task(id: RefreshKey(inputs: inputs, isActive: workspaceVisible && scenePhase != .background, requests: work.refreshRequests)) {
            guard workspaceVisible, scenePhase != .background else { return }
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled {
                await work.refresh(inputs)
                try? await Task.sleep(for: WorkItemStore.refreshInterval)
            }
        }
    }
}

extension SidebarTasksList {
    struct RefreshKey: Hashable {
        let inputs: WorkItemStore.Inputs
        let isActive: Bool
        let requests: Int
    }
}
#endif

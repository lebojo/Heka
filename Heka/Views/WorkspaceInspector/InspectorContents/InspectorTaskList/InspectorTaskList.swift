#if os(macOS)
import SwiftUI

struct InspectorTaskList: View {
    @Environment(\.workspaceVisible) private var workspaceVisible
    @Environment(\.scenePhase) private var scenePhase
    @Environment(WorkItemStore.self) private var work

    @State private var query = ""

    let projectID: UUID
    let path: String
    let refresh: Int

    private var isActive: Bool { workspaceVisible && scenePhase != .background }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.m) {
                SearchField(text: $query, prompt: "Filter tasks")
                if work.loading.contains(projectID) { ProgressView().controlSize(.small) }
            }
            .padding(Spacing.l)
            List {
                switch work.outcomes[projectID] {
                case nil: EmptyView()
                case .failed(let error): WorkItemFailureRow(error: error)
                case .loaded(let page): WorkItemPageRows(page: page, projectID: projectID, query: query)
                }
            }
            .listStyle(.plain)
        }
        .onChange(of: refresh) { work.invalidate(projectID) }
        .task(id: RefreshKey(projectID: projectID, path: path, isActive: isActive, refresh: refresh)) {
            guard isActive else { return }
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled {
                await work.refresh(projectID, at: path)
                try? await Task.sleep(for: WorkItemStore.refreshInterval)
            }
        }
    }
}

extension InspectorTaskList {
    struct RefreshKey: Hashable {
        let projectID: UUID
        let path: String
        let isActive: Bool
        let refresh: Int
    }
}
#endif

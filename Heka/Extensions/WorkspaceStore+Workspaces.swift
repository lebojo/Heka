#if os(macOS)
import Foundation

extension WorkspaceStore {
    func movableWorkspaces(for projectID: UUID, among workspaces: [HekaWorkspace]) -> [HekaWorkspace] {
        guard let project = projects.first(where: { $0.id == projectID }) else { return [] }
        return workspaces.filter { $0.environmentID == project.environment && $0.id != project.workspace }
    }
}
#endif

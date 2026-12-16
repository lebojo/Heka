#if os(macOS)
import Foundation

extension WorkspaceStore {
    func movableWorkspaces(for projectID: UUID, among environments: [HekaEnvironment]) -> [HekaEnvironment] {
        guard let project = projects.first(where: { $0.id == projectID }), project.environment == HekaEnvironment.mainID else { return [] }
        return environments.filter { $0.runsOnThisMac && $0.id != project.workspace }
    }
}
#endif

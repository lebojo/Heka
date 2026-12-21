#if os(macOS)
import Foundation
import Observation

@MainActor @Observable final class WorkspaceSlide {
    struct Request: Equatable {
        let id = UUID()
        let target: UUID
        let source: UUID?
    }

    static let fallbackDelay = Duration.milliseconds(900)

    private(set) var request: Request?
    @ObservationIgnored private var mounted = 0

    func mount() { mounted += 1 }

    func unmount() { mounted = max(mounted - 1, 0) }

    func go(to target: UUID, from source: UUID? = nil, in environments: EnvironmentStore) {
        guard target != environments.activeWorkspaceID, environments.workspace(target) != nil else { return }
        guard mounted > 0 else {
            environments.activeWorkspaceID = target
            return
        }
        let request = Request(target: target, source: source)
        self.request = request
        Task { [weak self, environments] in
            try? await Task.sleep(for: Self.fallbackDelay)
            guard self?.request == request, environments.activeWorkspaceID != target, environments.workspace(target) != nil else { return }
            environments.activeWorkspaceID = target
        }
    }
}
#endif

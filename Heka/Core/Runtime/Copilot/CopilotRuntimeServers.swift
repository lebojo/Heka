import Foundation
import Synchronization

enum CopilotRuntimeServers {
    private static let servers = Mutex<[UUID: CopilotRuntimeServer]>([:])

    static func server(for environmentID: UUID) -> CopilotRuntimeServer {
        guard environmentID != HekaEnvironment.mainID else { return .shared }
        return servers.withLock { servers in
            if let existing = servers[environmentID] { return existing }
            let server = CopilotRuntimeServer(launcher: ContainerRuntimeLauncher(environmentID: environmentID))
            servers[environmentID] = server
            return server
        }
    }

    static func discard(_ environmentID: UUID) async {
        guard let server = servers.withLock({ $0.removeValue(forKey: environmentID) }) else { return }
        await server.shutdown()
    }
}

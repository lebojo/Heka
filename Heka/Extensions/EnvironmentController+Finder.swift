#if os(macOS)
import AppKit

extension EnvironmentController {
    func showHomeInFinder(for id: UUID) throws {
        let home = homeFolder(for: id)
        if !FileManager.default.fileExists(atPath: home.path) {
            try EnvironmentDisk.prepareHome(for: id, in: applicationDirectory)
        }
        NSWorkspace.shared.activateFileViewerSelecting([home])
    }
}
#endif

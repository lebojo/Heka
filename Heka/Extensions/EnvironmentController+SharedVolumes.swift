import Foundation

extension EnvironmentController {
    @discardableResult
    func addSharedVolume(named name: String, source: SharedVolumeSource, access: [UUID: SharedVolumeAccess]) throws -> SharedVolume {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SharedVolume.isValidName(name) else {
            throw WorkspaceError(message: String(localized: "A shared volume name can’t be empty or contain “/”, “,” or “:”."))
        }
        guard !store.sharedVolumes.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw WorkspaceError(message: String(localized: "A shared volume named “\(name)” already exists."))
        }
        let folder: URL
        let isManaged: Bool
        switch source {
        case .managed:
            folder = try SharedVolumeFolders.createManaged(named: name, in: applicationDirectory)
            isManaged = true
        case .folder(let url):
            try SharedVolumeFolders.validate(url, applicationDirectory: applicationDirectory, hostHome: hostHome, sharedVolumes: store.sharedVolumes)
            folder = url
            isManaged = false
        }
        let volume = SharedVolume(name: name, hostPath: folder.standardizedFileURL.path, isManaged: isManaged, access: access)
        do {
            try store.add(volume)
        } catch {
            if isManaged { try? FileManager.default.removeItem(at: folder) }
            throw error
        }
        return volume
    }

    func deleteSharedVolume(_ id: UUID) throws {
        guard let volume = store.sharedVolumes.first(where: { $0.id == id }) else { return }
        let folder = URL(fileURLWithPath: volume.hostPath)
        if volume.isManaged, SharedVolumeFolders.isManaged(volume.hostPath, in: applicationDirectory),
           FileManager.default.fileExists(atPath: volume.hostPath) {
            do {
                try trashItem(folder)
            } catch {
                throw EnvironmentLifecycleError.trashFailed(path: volume.hostPath, detail: error.localizedDescription)
            }
        }
        try store.removeSharedVolume(id)
    }
}

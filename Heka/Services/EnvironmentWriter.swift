import Foundation

actor EnvironmentWriter {
    private let fileURL: URL
    private var writtenRevision: UInt64 = 0

    init(fileURL: URL) { self.fileURL = fileURL }

    func write(_ snapshot: EnvironmentConfiguration, revision: UInt64) throws {
        guard revision > writtenRevision else { return }
        try EnvironmentDisk.save(snapshot, to: fileURL)
        writtenRevision = revision
    }
}

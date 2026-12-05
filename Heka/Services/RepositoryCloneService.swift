import Foundation
import os

enum RepositoryCloneService {
    private struct Destination {
        let url: URL
        let isNew: Bool

        func removePartialClone() {
            let fileManager = FileManager.default
            if isNew {
                try? fileManager.removeItem(at: url)
            } else {
                let children = (try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
                children.forEach { try? fileManager.removeItem(at: $0) }
            }
        }
    }

    @concurrent static func clone(_ request: RepositoryCloneRequest, timeout: TimeInterval = 86_400,
                                  progress: @escaping @Sendable (RepositoryCloneProgress) -> Void) async throws -> URL {
        let destination = try prepare(request)
        let reader = OSAllocatedUnfairLock(initialState: RepositoryCloneProgressReader())
        do {
            try Task.checkCancellation()
            let observer: @Sendable (Data) -> Void = { data in
                if let update = reader.withLock({ $0.read(data) }) { progress(update) }
            }
            if GitInvoker.isInEnvironment(request.parent.path) {
                guard let folder = GitInvoker.containerPath(forHost: destination.url.path, near: request.parent.path) else {
                    throw ReadCommandError(message: String(localized: "This folder isn’t reachable from inside the environment."))
                }
                _ = try await GitInvoker.output(["clone", "--progress", "--", request.gitSource, folder], at: request.parent.path,
                                                timeout: timeout, limit: 65_536, readOnly: false, overflow: .discard,
                                                observingErrors: observer)
            } else {
                _ = try await CommandRunner.output(URL(fileURLWithPath: "/usr/bin/env"),
                                                   ["PATH=" + ReadCommand.searchPath, "/usr/bin/git", "clone", "--progress", "--",
                                                    request.gitSource, destination.url.path],
                                                   at: request.parent.path, timeout: timeout, limit: 65_536, readOnly: false,
                                                   overflow: .discard, observingErrors: observer)
            }
        } catch is CancellationError {
            destination.removePartialClone()
            throw CancellationError()
        } catch {
            let output = reader.withLock(\.output)
            let explained = !RepositoryCloneFailure.details(in: output).isEmpty
            let failure = RepositoryCloneFailure(gitOutput: explained ? output : error.localizedDescription,
                                                 destination: destination.url.path.abbreviatingHome)
            if !failure.keepsClone { destination.removePartialClone() }
            throw failure
        }
        return URL(fileURLWithPath: WorkspacePath.canonical(destination.url), isDirectory: true)
    }

    private static func prepare(_ request: RepositoryCloneRequest) throws -> Destination {
        try request.validate()
        guard WorkspacePath.isFolder(request.parent) else {
            throw RepositoryCloneFailure.missingParent(request.parent.path.abbreviatingHome)
        }
        let fileManager = FileManager.default
        let url = request.destination
        guard fileManager.fileExists(atPath: url.path) else {
            do { try fileManager.createDirectory(at: url, withIntermediateDirectories: false) }
            catch { throw RepositoryCloneFailure.git(error.localizedDescription) }
            return Destination(url: url, isNew: true)
        }
        guard WorkspacePath.isFolder(url), (try? fileManager.contentsOfDirectory(atPath: url.path))?.isEmpty == true else {
            throw RepositoryCloneFailure.destinationExists(name: request.name, parent: request.parent.path.abbreviatingHome)
        }
        return Destination(url: url, isNew: false)
    }
}

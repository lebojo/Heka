import Foundation
import Observation

@MainActor @Observable final class RepositoryCloner {
    private(set) var isCloning = false
    private(set) var progress: RepositoryCloneProgress?
    private(set) var error: String?
    private(set) var clonedRepository: URL?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    func start(_ request: RepositoryCloneRequest, store: WorkspaceStore) {
        guard !isCloning else { return }
        guard store.canImport else {
            error = String(localized: "An import is already in progress.")
            return
        }
        do { try store.requireActiveEnvironment(containing: WorkspacePath.canonical(request.parent)) } catch {
            self.error = error.localizedDescription
            return
        }
        generation += 1
        let current = generation
        isCloning = true
        progress = nil
        error = nil
        clonedRepository = nil
        task = Task {
            await run(request, store: store, generation: current)
            if generation == current {
                isCloning = false
                task = nil
            }
        }
    }

    func cancel() {
        task?.cancel()
    }

    func reset() {
        guard !isCloning else { return }
        progress = nil
        error = nil
        clonedRepository = nil
    }

    func stop(upTo limit: Duration) async {
        cancel()
        let deadline = ContinuousClock.now + limit
        while isCloning, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func run(_ request: RepositoryCloneRequest, store: WorkspaceStore, generation: Int) async {
        let repository: URL
        do {
            repository = try await RepositoryCloneService.clone(request) { [weak self] update in
                Task { @MainActor in self?.receive(update, generation: generation) }
            }
        } catch is CancellationError {
            error = String(localized: "Clone stopped. The partial folder was removed.")
            return
        } catch {
            self.error = error.localizedDescription
            return
        }
        do {
            try await Task {
                while store.isImporting { try await Task.sleep(for: .milliseconds(200)) }
                try await store.addLocation(repository)
            }.value
            clonedRepository = repository
        } catch {
            self.error = String(localized: "The repository was cloned to \(repository.path.abbreviatingHome), but it couldn’t be added: \(error.localizedDescription)")
        }
    }

    private func receive(_ update: RepositoryCloneProgress, generation: Int) {
        guard isCloning, self.generation == generation else { return }
        progress = update
    }
}

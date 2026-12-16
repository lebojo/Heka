import Foundation

extension GitActionQueue {
    func performReporting(_ action: GitAction, run: @escaping Command) async throws {
        guard !(await perform(action, run: run)) else { return }
        if let failure, failure.action == action { throw ReadCommandError(message: failure.error) }
        throw ReadCommandError(message: String(localized: "The action was stopped on the Mac before it finished."))
    }
}

import Foundation

enum DictationState: Equatable, Sendable {
    enum Event: Equatable, Sendable {
        case start
        case prepared
        case stop
        case cancel
        case finished
        case failed(DictationFailure)
    }

    case idle
    case preparing
    case listening
    case finishing
    case failed(DictationFailure)

    var isActive: Bool {
        switch self {
        case .preparing, .listening, .finishing: true
        case .idle, .failed: false
        }
    }

    func applying(_ event: Event) -> DictationState {
        switch (self, event) {
        case (_, .failed(let failure)): .failed(failure)
        case (.idle, .start), (.failed, .start): .preparing
        case (.preparing, .prepared): .listening
        case (.preparing, .stop): .idle
        case (.listening, .stop): .finishing
        case (.preparing, .finished), (.listening, .finished), (.finishing, .finished): .idle
        case (.preparing, .cancel), (.listening, .cancel), (.finishing, .cancel), (.failed, .cancel): .idle
        default: self
        }
    }
}

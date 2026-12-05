import Foundation

enum EnvironmentServiceStart: Equatable, Sendable {
    case idle, starting
    case failed(String)

    var isStarting: Bool { self == .starting }

    var failure: String? {
        if case .failed(let message) = self { message } else { nil }
    }
}

import Foundation

struct EnvironmentOperation: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case pullingImage(String?)
        case creating, starting, bootstrapping, stopping, deleting

        var title: String {
            switch self {
            case .pullingImage: String(localized: "Downloading the image…")
            case .creating: String(localized: "Creating the container…")
            case .starting: String(localized: "Starting…")
            case .bootstrapping: String(localized: "Installing the basic tools…")
            case .stopping: String(localized: "Stopping…")
            case .deleting: String(localized: "Deleting…")
            }
        }

        var isCancellable: Bool {
            switch self {
            case .pullingImage, .creating, .starting, .bootstrapping: true
            case .stopping, .deleting: false
            }
        }

        var progressLine: String? {
            if case .pullingImage(let line) = self { line } else { nil }
        }
    }

    var phase: Phase
    var error: String? = nil

    var isActive: Bool { error == nil }
}

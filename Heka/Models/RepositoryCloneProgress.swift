import Foundation

struct RepositoryCloneProgress: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case preparing, receiving, resolving, checkingOut

        init?(label: String) {
            switch label {
            case "Enumerating objects", "Counting objects", "Compressing objects": self = .preparing
            case "Receiving objects": self = .receiving
            case "Resolving deltas": self = .resolving
            case "Updating files", "Checking out files", "Filtering content": self = .checkingOut
            default: return nil
            }
        }

        var range: ClosedRange<Double> {
            switch self {
            case .preparing: 0...0.05
            case .receiving: 0.05...0.8
            case .resolving: 0.8...0.9
            case .checkingOut: 0.9...1
            }
        }

        var title: String {
            switch self {
            case .preparing: String(localized: "Preparing the repository…")
            case .receiving: String(localized: "Receiving objects…")
            case .resolving: String(localized: "Resolving deltas…")
            case .checkingOut: String(localized: "Checking out files…")
            }
        }
    }

    let phase: Phase
    let percent: Int

    var fraction: Double {
        phase.range.lowerBound + (phase.range.upperBound - phase.range.lowerBound) * Double(percent) / 100
    }

    init(phase: Phase, percent: Int) {
        self.phase = phase
        self.percent = min(max(percent, 0), 100)
    }

    init?(line: String) {
        guard let match = line.wholeMatch(of: #/(?:remote: )?([A-Za-z ]+?):\s+(\d{1,3})%.*/#),
              let phase = Phase(label: String(match.output.1)), let percent = Int(match.output.2) else { return nil }
        self.init(phase: phase, percent: percent)
    }
}

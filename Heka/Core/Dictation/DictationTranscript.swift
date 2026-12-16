import Foundation

struct DictationTranscript: Equatable, Sendable {
    private(set) var finals: [String] = []
    private(set) var partial = ""

    var live: String {
        (finals + [partial]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    var insertion: String? {
        let text = finals.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    mutating func apply(_ event: DictationEvent) {
        switch event {
        case .level: break
        case .partial(let text): partial = DictationInsertion.normalized(text)
        case .final(let text):
            partial = ""
            let normalized = DictationInsertion.normalized(text)
            if !normalized.isEmpty { finals.append(normalized) }
        }
    }

    mutating func promotePartial() {
        guard !partial.isEmpty else { return }
        finals.append(partial)
        partial = ""
    }
}

enum DictationMeter {
    static let floorDecibels: Float = -50

    static func level(rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels - floorDecibels) / -floorDecibels))
    }
}

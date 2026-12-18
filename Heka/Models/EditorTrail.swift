import Foundation

struct EditorTrail<Stop: Equatable> {
    private(set) var stops: [Stop] = []
    private var origin: Stop?
    private var isReturning = false

    var canGoBack: Bool { !stops.isEmpty }

    mutating func willOpen(from origin: Stop) {
        self.origin = origin
        isReturning = false
    }

    mutating func willReturn() -> Stop? {
        guard let last = stops.last else { return nil }
        origin = nil
        isReturning = true
        return last
    }

    mutating func cancel() {
        origin = nil
        isReturning = false
    }

    mutating func didChange() {
        if isReturning { stops.removeLast() } else if let origin { stops.append(origin) }
        origin = nil
        isReturning = false
    }
}

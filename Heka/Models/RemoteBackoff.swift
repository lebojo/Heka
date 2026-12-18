import Foundation

protocol RateLimitReset: Error {
    var resetDate: Date? { get }
}

struct RemoteBackoff: Equatable, Sendable {
    static let maximum: Duration = .seconds(600)

    private(set) var failures = 0

    mutating func reset() {
        failures = 0
    }

    mutating func failed(interval: Duration, error: any Error, now: Date = .now) -> Duration {
        failures += 1
        let doubled = min(interval * (1 << min(failures, 20)), Self.maximum)
        guard let reset = (error as? any RateLimitReset)?.resetDate else { return doubled }
        return max(doubled, .seconds(max(0, reset.timeIntervalSince(now))))
    }
}

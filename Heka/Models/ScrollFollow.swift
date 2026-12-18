import CoreGraphics

struct ScrollFollow: Equatable, Sendable {
    struct Metrics: Equatable, Sendable {
        let contentHeight: CGFloat
        let viewportHeight: CGFloat
        let distanceFromTop: CGFloat
        let distanceFromBottom: CGFloat

        var isAtBottom: Bool { distanceFromBottom <= ScrollFollow.bottomTolerance }
        var isAtTop: Bool { distanceFromTop <= 1 }
        var isOverflowing: Bool { contentHeight > viewportHeight + 1 }

        func isResized(from previous: Metrics) -> Bool {
            abs(contentHeight - previous.contentHeight) > 0.5 || abs(viewportHeight - previous.viewportHeight) > 0.5
        }

        func isScrolledUp(from previous: Metrics) -> Bool {
            if abs(viewportHeight - previous.viewportHeight) > 0.5 { return false }
            if abs(contentHeight - previous.contentHeight) > 0.5 { return distanceFromTop < previous.distanceFromTop - 0.5 }
            return distanceFromBottom > previous.distanceFromBottom + 0.5
        }
    }

    static let bottomTolerance: CGFloat = 24

    private(set) var isFollowing = true
    private(set) var metrics: Metrics?
    private var seenItemIDs: Set<String> = []

    mutating func observe(_ new: Metrics, isUserScrolling: Bool, itemIDs: @autoclosure () -> [String] = []) -> Bool {
        let previous = metrics
        metrics = new
        if new.isAtBottom {
            resume()
            return false
        }
        let isResized = previous.map(new.isResized) ?? true
        let scrolledUp = previous.map { new.isScrolledUp(from: $0) } ?? false
        if isUserScrolling || scrolledUp {
            pause(seeing: itemIDs)
            return false
        }
        return isFollowing && isResized
    }

    mutating func resume() {
        isFollowing = true
        seenItemIDs = []
    }

    func unseenCount(of itemIDs: [String]) -> Int {
        isFollowing ? 0 : itemIDs.count { !seenItemIDs.contains($0) }
    }

    private mutating func pause(seeing itemIDs: () -> [String]) {
        guard isFollowing else { return }
        isFollowing = false
        seenItemIDs = Set(itemIDs())
    }
}

import Foundation

enum WorkspacePaging {
    static let commitFraction: CGFloat = 0.3
    static let flickVelocity: CGFloat = 450
    static let lockDistance: CGFloat = 4
    static let resistance: CGFloat = 0.55

    enum Axis: Equatable {
        case undecided, horizontal, vertical
    }

    struct Swipe: Equatable {
        private(set) var axis = Axis.undecided
        private(set) var travel: CGFloat = 0
        private var vertical: CGFloat = 0

        mutating func add(dx: CGFloat, dy: CGFloat) -> CGFloat {
            switch axis {
            case .horizontal:
                travel += dx
            case .vertical:
                vertical += dy
            case .undecided:
                travel += dx
                vertical += dy
                guard abs(travel) + abs(vertical) >= WorkspacePaging.lockDistance else { return 0 }
                axis = abs(travel) > abs(vertical) ? .horizontal : .vertical
                return axis == .horizontal ? travel : 0
            }
            return axis == .horizontal ? dx : 0
        }
    }

    static func target(index: Int, count: Int, offset: CGFloat, velocity: CGFloat, width: CGFloat) -> Int {
        guard width > 0, offset != 0, count > 1 else { return index }
        let agrees = velocity * offset > 0
        let reverses = velocity * offset < 0 && abs(velocity) >= flickVelocity
        let committed = !reverses && (abs(offset) >= width * commitFraction || (agrees && abs(velocity) >= flickVelocity))
        guard committed else { return index }
        return min(max(index + (offset > 0 ? -1 : 1), 0), count - 1)
    }

    static func displayed(_ travel: CGFloat, width: CGFloat, canGoBack: Bool, canGoForward: Bool) -> CGFloat {
        guard width > 0 else { return 0 }
        let free = travel > 0 ? canGoBack : canGoForward
        let distance = min(abs(travel), width * 2)
        let shown = free ? min(distance, width) : width * (1 - 1 / (distance * resistance / width + 1))
        return travel < 0 ? -shown : shown
    }

    static func neighbour(of index: Int, offset: CGFloat, count: Int) -> Int? {
        let next = index + (offset > 0 ? -1 : 1)
        return offset != 0 && next >= 0 && next < count ? next : nil
    }
}

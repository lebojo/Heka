#if os(macOS)
import SwiftUI
import Observation

@MainActor @Observable final class SidebarPager {
    enum Phase: Equatable {
        case idle, dragging, settling
    }

    static let settleDuration = 0.28

    private(set) var offset: CGFloat = 0
    private(set) var incoming: UUID?
    private(set) var incomingSide: CGFloat = 0
    private(set) var phase = Phase.idle
    private(set) var peekOpacity: CGFloat = 1
    private(set) var fades = false
    var width: CGFloat = 0
    var reducesMotion = false
    @ObservationIgnored private var order: [UUID] = []
    @ObservationIgnored private var active = UUID()
    @ObservationIgnored private var travel: CGFloat = 0

    var isBusy: Bool { phase != .idle }

    private var index: Int { order.firstIndex(of: active) ?? 0 }

    func begin(order: [UUID], active: UUID) {
        guard phase != .settling else { return }
        offset = 0
        incoming = nil
        self.order = order
        self.active = active
        travel = 0
        phase = .dragging
    }

    func drag(by delta: CGFloat) {
        guard phase == .dragging else { return }
        travel += delta
        guard !reducesMotion else { return }
        let neighbour = WorkspacePaging.neighbour(of: index, offset: travel, count: order.count)
        offset = WorkspacePaging.displayed(travel, width: width, canGoBack: index > 0, canGoForward: index < order.count - 1)
        let target = neighbour.map { order[$0] }
        if incoming != target {
            incoming = target
            incomingSide = travel > 0 ? -1 : 1
        }
    }

    func release(velocity: CGFloat) -> UUID? {
        guard phase == .dragging else { return nil }
        let targetIndex = WorkspacePaging.target(index: index, count: order.count, offset: travel, velocity: velocity, width: width)
        let target = targetIndex == index ? nil : order[targetIndex]
        guard !reducesMotion else {
            phase = .idle
            return target
        }
        phase = .settling
        withAnimation(.snappy(duration: Self.settleDuration)) { offset = target == nil ? 0 : (travel > 0 ? width : -width) }
        return target
    }

    func finish() async {
        try? await Task.sleep(for: .seconds(Self.settleDuration + 0.02))
    }

    func slide(to target: UUID, order: [UUID], active: UUID, reduceMotion: Bool) async {
        guard phase == .idle, let from = order.firstIndex(of: active), let to = order.firstIndex(of: target), from != to else { return }
        self.order = order
        self.active = active
        phase = .settling
        incoming = target
        incomingSide = reduceMotion ? 0 : (to < from ? -1 : 1)
        if reduceMotion {
            fades = true
            peekOpacity = 0
            offset = 0
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(.easeInOut(duration: 0.18)) { peekOpacity = 1 }
            try? await Task.sleep(for: .milliseconds(200))
        } else {
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(.snappy(duration: Self.settleDuration)) { offset = to < from ? width : -width }
            await finish()
        }
    }

    func rest() {
        offset = 0
        incoming = nil
        incomingSide = 0
        peekOpacity = 1
        fades = false
        travel = 0
        phase = .idle
    }
}
#endif

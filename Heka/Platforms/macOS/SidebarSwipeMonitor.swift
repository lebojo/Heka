#if os(macOS)
import AppKit
import SwiftUI

struct SidebarSwipeMonitor: NSViewRepresentable {
    let onBegin: @MainActor () -> Void
    let onDrag: @MainActor (CGFloat) -> Void
    let onEnd: @MainActor (CGFloat) -> Void

    func makeNSView(context: Context) -> SwipeMonitorView {
        SwipeMonitorView()
    }

    func updateNSView(_ view: SwipeMonitorView, context: Context) {
        view.onBegin = onBegin
        view.onDrag = onDrag
        view.onEnd = onEnd
    }

    static func dismantleNSView(_ view: SwipeMonitorView, coordinator: ()) {
        view.stop()
    }
}

@MainActor final class SwipeMonitorView: NSView {
    private static let velocityWindow: TimeInterval = 0.08

    var onBegin: @MainActor () -> Void = {}
    var onDrag: @MainActor (CGFloat) -> Void = { _ in }
    var onEnd: @MainActor (CGFloat) -> Void = { _ in }

    private var monitor: Any?
    private var swipe = WorkspacePaging.Swipe()
    private var isTracking = false
    private var isConsumingMomentum = false
    private var samples: [(time: TimeInterval, delta: CGFloat)] = []

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self else { return event }
            nonisolated(unsafe) let unsafeEvent = event
            let consumed = MainActor.assumeIsolated { self.consumes(unsafeEvent) }
            return consumed ? nil : event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isTracking && swipe.axis == .horizontal { onEnd(0) }
        isTracking = false
        isConsumingMomentum = false
    }

    private func consumes(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil, event.hasPreciseScrollingDeltas else { return false }
        guard event.momentumPhase.isEmpty else {
            let consumed = isConsumingMomentum
            if !event.momentumPhase.isDisjoint(with: [.ended, .cancelled]) { isConsumingMomentum = false }
            return consumed
        }
        if event.phase.contains(.mayBegin) || event.phase.contains(.began) {
            isTracking = bounds.contains(convert(event.locationInWindow, from: nil))
            isConsumingMomentum = false
            swipe = WorkspacePaging.Swipe()
            samples.removeAll(keepingCapacity: true)
            if event.phase.contains(.mayBegin) { return false }
        }
        guard isTracking else { return false }
        let finished = !event.phase.isDisjoint(with: [.ended, .cancelled])
        let direction: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        let wasUndecided = swipe.axis == .undecided
        let delta = swipe.add(dx: event.scrollingDeltaX * direction, dy: event.scrollingDeltaY)
        guard swipe.axis == .horizontal else {
            if finished { isTracking = false }
            return false
        }
        if wasUndecided { onBegin() }
        onDrag(delta)
        samples.append((event.timestamp, delta))
        guard finished else { return true }
        isTracking = false
        isConsumingMomentum = true
        onEnd(event.phase.contains(.cancelled) ? 0 : velocity(at: event.timestamp))
        return true
    }

    private func velocity(at end: TimeInterval) -> CGFloat {
        let recent = samples.filter { end - $0.time <= Self.velocityWindow }
        guard let first = recent.first, end > first.time else { return 0 }
        return recent.dropFirst().reduce(0) { $0 + $1.delta } / CGFloat(end - first.time)
    }
}
#endif

#if os(macOS)
import AppKit
import SwiftUI

struct WindowAccessor: NSViewRepresentable {
    let window: WindowState
    let store: WorkspaceStore

    func makeNSView(context: Context) -> AccessorView {
        AccessorView(window: window, store: store)
    }

    func updateNSView(_ view: AccessorView, context: Context) {}
}

final class AccessorView: NSView {
    private let state: WindowState
    private let store: WorkspaceStore
    private var observers: [NSObjectProtocol] = []

    init(window: WindowState, store: WorkspaceStore) {
        state = window
        self.store = store
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObserving()
        guard let window else { return }
        let state = state
        let store = store
        state.focusWindow = { [weak window] in
            guard let window else { return }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        state.isVisible = window.occlusionState.contains(.visible)
        if window.isKeyWindow { store.activate(state) }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { store.activate(state) }
        })
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak window] _ in
            MainActor.assumeIsolated { state.isVisible = window?.occlusionState.contains(.visible) ?? false }
        })
        observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                store.unregister(state)
                self?.stopObserving()
            }
        })
    }

    private func stopObserving() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }
}
#endif

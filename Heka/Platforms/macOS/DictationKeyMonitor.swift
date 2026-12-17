import AppKit

@MainActor final class DictationKeyMonitor: DictationKeyMonitoring {
    private static let escapeKeyCode: UInt16 = 53

    private var monitor: Any?
    private var resignation: (any NSObjectProtocol)?

    func begin(pushToTalk: Bool, onEscape: @escaping @MainActor () -> Void, onRelease: @escaping @MainActor () -> Void) {
        end()
        let combination = ShortcutStore.shared.combination(for: .dictate)
        let startedHolding = NSEvent.modifierFlags.keyModifiers.isSuperset(of: combination.modifiers)
        let events: NSEvent.EventTypeMask = pushToTalk ? [.keyDown, .keyUp, .flagsChanged] : [.keyDown]
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { event in
            switch event.type {
            case .keyDown where event.keyCode == Self.escapeKeyCode && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty:
                MainActor.assumeIsolated { onEscape() }
                return nil
            case .keyUp where startedHolding && combination.isReleased(keyUp: event.charactersIgnoringModifiers):
                MainActor.assumeIsolated { onRelease() }
            case .flagsChanged where startedHolding && combination.isReleased(whileHolding: event.modifierFlags.keyModifiers):
                MainActor.assumeIsolated { onRelease() }
            default: break
            }
            return event
        }
        if pushToTalk {
            resignation = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { onRelease() }
            }
        }
    }

    func end() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let resignation { NotificationCenter.default.removeObserver(resignation) }
        monitor = nil
        resignation = nil
    }
}

private extension NSEvent.ModifierFlags {
    var keyModifiers: KeyCombination.Modifiers {
        var result: KeyCombination.Modifiers = []
        if contains(.command) { result.insert(.command) }
        if contains(.shift) { result.insert(.shift) }
        if contains(.option) { result.insert(.option) }
        if contains(.control) { result.insert(.control) }
        return result
    }
}

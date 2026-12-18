#if os(macOS)
import AppKit
import Carbon.HIToolbox

enum JumpPaletteKey {
    case previous, next, jump, reveal, close

    init?(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch (Int(event.keyCode), modifiers) {
        case (kVK_UpArrow, []), (kVK_ANSI_P, .control): self = .previous
        case (kVK_DownArrow, []), (kVK_ANSI_N, .control): self = .next
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): self = .jump
        case (kVK_Return, .command), (kVK_ANSI_KeypadEnter, .command): self = .reveal
        case (kVK_Escape, []): self = .close
        default: return nil
        }
    }
}

@MainActor final class JumpPaletteKeyboard {
    private static let focusAttempts = 30
    private static var focusing: Task<Void, Never>?

    private var monitor: Any?
    private weak var window: NSWindow?
    private weak var previousResponder: NSResponder?

    func start(handling handle: @escaping @MainActor (JumpPaletteKey) -> Void) {
        guard monitor == nil else { return }
        Self.focusing?.cancel()
        window = NSApp.keyWindow
        previousResponder = window?.firstResponder
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let window = self?.window, event.window === window, let key = JumpPaletteKey(event),
                  (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
            handle(key)
            return nil
        }
    }

    func stop(focusing terminal: @escaping @MainActor () -> NSView?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        Self.focusing = Task { @MainActor [window, previousResponder] in
            guard let window else { return }
            for _ in 0..<Self.focusAttempts {
                if let terminal = terminal(), terminal.window === window {
                    window.makeFirstResponder(terminal)
                    return
                }
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
            }
            if (previousResponder as? NSView)?.window === window { window.makeFirstResponder(previousResponder) }
        }
    }
}
#endif

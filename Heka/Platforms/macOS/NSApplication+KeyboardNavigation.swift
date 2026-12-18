#if os(macOS)
import AppKit

extension NSApplication {
    var isNavigatingWithKeyboard: Bool {
        guard let event = currentEvent, event.type == .keyDown, !event.modifierFlags.contains(.command) else { return false }
        let responder = keyWindow?.firstResponder
        return responder is NSTableView || responder is NSText
    }
}
#endif

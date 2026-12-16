#if os(macOS)
import Foundation

@MainActor final class EditorBufferHolder {
    private var buffer: EditorBuffer?

    func resolve(_ make: () -> EditorBuffer) -> EditorBuffer {
        if let buffer { return buffer }
        let created = make()
        buffer = created
        return created
    }
}
#endif

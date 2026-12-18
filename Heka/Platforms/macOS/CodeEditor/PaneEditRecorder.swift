#if os(macOS)
import Foundation

@MainActor final class PaneEditRecorder {
    private let edits: PaneEdits
    private var pending: Task<Void, Never>?

    init(edits: PaneEdits) {
        self.edits = edits
    }

    func textChanged(of buffer: EditorBuffer) {
        pending?.cancel()
        let isRecorded = edits.buffers.isDirty(edits.paneID)
        if buffer.isDirty != isRecorded {
            record(buffer)
            if buffer.isDirty { edits.focus() }
        } else if buffer.isDirty {
            pending = Task { [weak self, weak buffer] in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self, let buffer, edits.buffers.isDirty(edits.paneID) else { return }
                record(buffer)
            }
        }
    }

    func flush(_ buffer: EditorBuffer) {
        pending?.cancel()
        if edits.buffers.isDirty(edits.paneID) { record(buffer) }
    }

    private func record(_ buffer: EditorBuffer) {
        edits.buffers.record(text: buffer.text, saved: buffer.savedContent, for: edits.paneID)
    }
}
#endif

import Foundation
import Observation

@MainActor @Observable final class UnsavedEdits {
    private(set) var editors: Set<UUID> = []

    var isEmpty: Bool { editors.isEmpty }

    func mark(_ editor: UUID, isDirty: Bool) {
        if isDirty { editors.insert(editor) } else { editors.remove(editor) }
    }
}

import Foundation
import Observation

@MainActor @Observable final class WindowSelection {
    var id: UUID? {
        didSet { if oldValue != id { didChange?(oldValue) } }
    }
    var revealRequest: SidebarReveal?
    var pageRequest: SidebarPage?
    var highlightedBlockID: UUID?
    @ObservationIgnored var didChange: (@MainActor (UUID?) -> Void)?

    var listSelection: UUID? {
        get { id }
        set {
            #if os(macOS)
            guard let newValue else { return }
            #endif
            id = newValue
        }
    }
}

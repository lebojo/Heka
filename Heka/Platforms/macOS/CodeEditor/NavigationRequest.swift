#if os(macOS)
import AppKit

struct NavigationRequest: Equatable {
    enum Kind: Equatable {
        case definition, references, hover
    }

    let id = UUID()
    let kind: Kind
    let offset: Int
}

struct HoverInfo: Equatable {
    let id = UUID()
    let markdown: String
    let offset: Int
}

struct VimCommand: Equatable {
    let id = UUID()
    let event: VimEvent
}
#endif

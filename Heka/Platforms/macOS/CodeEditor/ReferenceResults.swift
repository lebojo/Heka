#if os(macOS)
import SwiftUI

struct ReferenceResults {
    let title: LocalizedStringKey
    let rows: [ReferenceRow]
    let omitted: Int
}
#endif

import SwiftUI

enum ReviewReplyPhase: Hashable, Sendable {
    case drafting, posting

    var title: LocalizedStringKey {
        switch self {
        case .drafting: "Drafting a reply…"
        case .posting: "Posting…"
        }
    }
}

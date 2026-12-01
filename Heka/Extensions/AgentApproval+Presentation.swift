import SwiftUI

extension AgentApproval.Kind {
    var symbol: String {
        switch self {
        case .command: "terminal"
        case .fileChange: "doc.badge.ellipsis"
        case .permission: "lock.shield"
        case .question: "questionmark.bubble"
        }
    }
}

extension AgentApproval.Decision {
    var title: String {
        switch self {
        case .allowOnce: String(localized: "Allow Once")
        case .allowForSession: String(localized: "Allow for This Session")
        case .deny: String(localized: "Deny")
        case .cancel: String(localized: "Deny and Interrupt")
        }
    }

    var role: ButtonRole? {
        switch self {
        case .allowOnce, .allowForSession: nil
        case .deny, .cancel: .cancel
        }
    }

    var isPrimary: Bool { self == .allowOnce }
}

extension AgentApproval {
    var shownDecisions: [Decision] {
        decisions.isEmpty && kind != .question ? [.allowOnce, .deny] : decisions
    }

    func title(for decision: Decision) -> String {
        kind == .question && decision == .cancel ? String(localized: "Dismiss Question") : decision.title
    }
}

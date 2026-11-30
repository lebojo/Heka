import SwiftUI

extension AgentPanel.Action {
    var buttonRole: ButtonRole? { role == .destructive ? .destructive : nil }
}

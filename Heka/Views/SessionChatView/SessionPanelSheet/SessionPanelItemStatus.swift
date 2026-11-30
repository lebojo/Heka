import SwiftUI

struct SessionPanelItemStatus: View {
    let state: AgentPanel.Item.State?

    private var symbol: String? {
        switch state {
        case .selected, .unselected: "checkmark"
        case .running: "circle.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .disabled: "minus.circle"
        case .on, .off, nil: nil
        }
    }

    private var tint: Color {
        switch state {
        case .running: Color.success
        case .failed: Color.danger
        case .disabled: Color.textTertiary
        default: Color.accentColor
        }
    }

    private var label: LocalizedStringKey {
        switch state {
        case .selected: "Selected"
        case .running: "Running"
        case .failed: "Failed"
        case .disabled: "Disabled"
        default: ""
        }
    }

    var body: some View {
        if let symbol {
            Image(systemName: symbol)
                .font(state == .running ? Font.xxs : Font.caption.weight(.semibold))
                .foregroundStyle(tint)
                .opacity(state == .unselected ? 0 : 1)
                .frame(width: IconSize.s)
                .accessibilityLabel(label)
                .accessibilityHidden(state == .unselected)
        }
    }
}

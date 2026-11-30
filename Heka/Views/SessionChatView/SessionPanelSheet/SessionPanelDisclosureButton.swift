import SwiftUI

struct SessionPanelDisclosureButton: View {
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(Motion.standard) { isExpanded.toggle() }
        } label: {
            Image(systemName: "chevron.right")
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .foregroundStyle(Color.textSecondary)
        }
        .buttonStyle(.borderless)
        .help(isExpanded ? "Hide Details" : "Show Details")
        .accessibilityLabel(isExpanded ? "Hide Details" : "Show Details")
    }
}

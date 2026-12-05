#if os(macOS)
import SwiftUI

struct EnvironmentSwitcherLabel: View {
    let environment: HekaEnvironment

    private var tint: Color { environment.tint?.color ?? Color.textSecondary }

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: environment.displaySymbol.systemName)
            Text(environment.name).lineLimit(1)
        }
        .font(Font.m)
        .foregroundStyle(tint)
    }
}
#endif

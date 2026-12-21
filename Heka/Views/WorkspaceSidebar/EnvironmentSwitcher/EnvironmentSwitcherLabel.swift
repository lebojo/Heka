#if os(macOS)
import SwiftUI

struct EnvironmentSwitcherLabel: View {
    @Environment(EnvironmentStore.self) private var environments

    let workspace: HekaWorkspace

    private var tint: Color { environments.tint(of: workspace)?.color ?? Color.textSecondary }

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: environments.displaySymbol(of: workspace).systemName)
            Text(workspace.name).lineLimit(1)
            Image(systemName: "chevron.down")
                .imageScale(.small)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
        }
        .font(Font.m)
        .foregroundStyle(tint)
    }
}
#endif

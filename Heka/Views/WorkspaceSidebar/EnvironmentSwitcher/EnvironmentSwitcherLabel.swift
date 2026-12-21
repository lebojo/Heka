#if os(macOS)
import SwiftUI

struct EnvironmentSwitcherLabel: View {
    @Environment(EnvironmentStore.self) private var environments

    let workspace: HekaWorkspace
    let showsEnvironment: Bool

    private var tint: Color { environments.tint(of: workspace)?.color ?? Color.textSecondary }
    private var environmentName: String? {
        guard showsEnvironment, let name = environments.environment(workspace.environmentID)?.name, name != workspace.name else { return nil }
        return name
    }

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: environments.displaySymbol(of: workspace).systemName)
                .foregroundStyle(tint)
            Text(workspace.name)
                .font(showsEnvironment ? Font.headline : Font.m)
                .foregroundStyle(tint)
                .lineLimit(1)
                .layoutPriority(1)
            if let environmentName {
                Text(environmentName)
                    .font(.caption).foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.down")
                .imageScale(.small)
                .foregroundStyle(Color.textSecondary)
                .accessibilityHidden(true)
        }
        .font(Font.m)
    }
}
#endif

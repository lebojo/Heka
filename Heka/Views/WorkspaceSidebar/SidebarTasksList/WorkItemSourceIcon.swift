#if os(macOS)
import SwiftUI

struct WorkItemSourceIcon: View {
    let item: WorkItem

    private var symbol: String {
        switch (item.source, item.kind) {
        case (_, .changeRequest): "arrow.triangle.pull"
        case (.github, _), (.gitlab, _): "circle.dotted"
        case (.linear, _): "scope"
        case (.jira, _): "square.stack.3d.up"
        }
    }

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(Color.textSecondary)
            .frame(width: IconSize.m)
            .help(item.source.title)
            .accessibilityHidden(true)
    }
}
#endif

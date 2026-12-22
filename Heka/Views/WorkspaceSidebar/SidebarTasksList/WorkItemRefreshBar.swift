#if os(macOS)
import SwiftUI

struct WorkItemRefreshBar: View {
    @Environment(WorkItemStore.self) private var work

    var body: some View {
        HStack(spacing: Spacing.s) {
            if work.isRefreshing {
                ProgressView().controlSize(.small)
                Text("Loading tasks…").font(Font.caption).foregroundStyle(Color.textSecondary)
            }
            Group {
                if work.isRefreshing {
                    Button("Stop", systemImage: "stop.circle") { work.stop() }
                        .help("Stop Loading")
                } else {
                    Button("Refresh", systemImage: "arrow.clockwise") { work.requestRefresh() }
                        .help("Refresh Tasks")
                }
            }
            .padding(.leading, Spacing.s).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .padding(.horizontal, Spacing.l).padding(.bottom, Spacing.s)
    }
}
#endif

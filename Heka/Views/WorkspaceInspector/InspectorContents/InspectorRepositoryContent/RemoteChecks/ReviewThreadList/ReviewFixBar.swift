#if os(macOS)
import SwiftUI

struct ReviewFixBar: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(ReviewSession.self) private var review

    let threads: [ReviewThread]
    let source: any InspectorSource

    private var selected: [ReviewThread] {
        threads.filter { review.selection.contains($0.id) }
    }

    private var isAllSelected: Bool {
        review.selectsAll(of: threads)
    }

    private var hasUnresolvedThreads: Bool {
        threads.contains { !$0.isResolved }
    }

    var body: some View {
        HStack(spacing: Spacing.s) {
            Button(isAllSelected ? "Deselect All" : "Select All") { review.toggleSelection(of: threads) }
                .disabled(!hasUnresolvedThreads)
            Spacer(minLength: Spacing.xs)
            Button("Fix with \(settings.agentLaunch.agent.title)…", systemImage: "wand.and.sparkles", action: openFix)
                .disabled(selected.isEmpty)
                .help("Select comments with their checkbox or ⌘-click, then send them to an agent")
        }
        .controlSize(.small)
        .sheet(isPresented: .constant(review.fix != nil)) {
            if let draft = Binding(Bindable(review).fix) {
                ReviewFixSheet(draft: draft, source: source)
            }
        }
    }

    private func openFix() {
        review.fix = ReviewFixDraft(threads: selected, template: settings.prompts.reviewFix, agent: settings.agentLaunch.agent)
    }
}
#endif

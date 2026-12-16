#if os(iOS)
import SwiftUI

struct ReviewFixSelectionBar: View {
    @Environment(ReviewSession.self) private var review

    @State private var isConfirming = false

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
            if source.isRunningAgent {
                ProgressView().controlSize(.small)
            }
            Button("Fix with Agent…", systemImage: "wand.and.sparkles") { isConfirming = true }
                .disabled(selected.isEmpty || source.isRunningAgent)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .controlSize(.small)
        .confirmationDialog("\(selected.count) comments selected", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Send to the Agent on the Mac", action: send)
        } message: {
            Text("The Mac opens a new terminal with its default agent and the selected comments, then this device shows it.")
        }
    }

    private func send() {
        source.fixReviews(selected)
        review.selection.removeAll()
    }
}
#endif

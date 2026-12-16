#if os(iOS)
import SwiftUI

struct ReviewFixSelectionBar: View {
    @Environment(ReviewSession.self) private var review

    @State private var isPreparing = false
    @State private var error: String?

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
            if isPreparing || source.isRunningAgent {
                ProgressView().controlSize(.small)
            }
            Button("Fix with Agent…", systemImage: "wand.and.sparkles", action: prepare)
                .disabled(selected.isEmpty || isPreparing || source.isRunningAgent)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .controlSize(.small)
        .sheet(isPresented: Binding(get: { review.fix != nil }, set: { if !$0 { review.fix = nil } })) {
            if let draft = Binding(Bindable(review).fix) {
                ReviewFixSheet(draft: draft, source: source, stopPreparing: {},
                               onSent: { review.selection.removeAll(); review.fix = nil }, onClose: { review.fix = nil })
            }
        }
        .alert("Couldn’t Prepare the Fix", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func prepare() {
        let chosen = selected
        isPreparing = true
        Task {
            defer { isPreparing = false }
            do { review.fix = try await source.prepareReviewFix(for: chosen) }
            catch is CancellationError {}
            catch { self.error = error.localizedDescription }
        }
    }
}
#endif

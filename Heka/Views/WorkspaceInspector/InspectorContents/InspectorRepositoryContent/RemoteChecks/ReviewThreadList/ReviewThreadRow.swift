import SwiftUI

struct ReviewThreadRow: View {
    @Environment(InspectorPreviews.self) private var previews
    @Environment(ReviewSession.self) private var review

    @Binding var isSelected: Bool

    let thread: ReviewThread
    let root: String
    let bases: [ComparisonBranch]
    let source: any InspectorSource

    private var isExpanded: Bool { review.expanded.contains(thread.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                if source.canRunAgents {
                    #if os(macOS)
                    Toggle("Select", isOn: $isSelected).toggleStyle(.checkbox).labelsHidden()
                    #else
                    Button { isSelected.toggle() } label: { Image(systemName: isSelected ? "checkmark.circle.fill" : "circle") }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Select")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    #endif
                }
                Button(action: open) { ReviewThreadSummary(thread: thread) }
                    .buttonStyle(.plain)
                    .help(thread.change == nil ? "Show the thread" : "Open the diff at this comment")
                    #if os(macOS)
                    .highPriorityGesture(TapGesture().modifiers(.command).onEnded { isSelected.toggle() },
                                         including: source.canRunAgents ? .all : .subviews)
                    #endif
                Button(action: toggleExpansion) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.borderless)
                .help(isExpanded ? "Hide the thread" : "Show the thread")
                .accessibilityLabel(isExpanded ? "Hide the thread" : "Show the thread")
            }
            if isExpanded {
                ReviewThreadDetail(thread: thread, root: root, bases: bases, source: source)
            }
        }
        .padding(Spacing.xs)
        .background(isSelected ? Color.selectionFill : Color.clear, in: .rect(cornerRadius: Radius.m))
    }

    private func open() {
        guard thread.change != nil else { return toggleExpansion() }
        previews.review(thread, against: bases, at: root)
    }

    private func toggleExpansion() {
        review.expanded[contains: thread.id].toggle()
    }
}

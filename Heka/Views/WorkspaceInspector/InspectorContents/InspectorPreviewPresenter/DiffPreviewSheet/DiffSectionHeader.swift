import SwiftUI

struct DiffSectionHeader: View {
    let section: GitDiffSection

    var body: some View {
        HStack(spacing: Spacing.m) {
            Text(section.kind.title).font(.sectionTitle)
            DiffStats(additions: section.additions, deletions: section.deletions)
                .padding(.trailing, Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
            Button("Copy Diff", action: copyPatch)
                .buttonStyle(.borderless).font(.caption)
                .disabled(!section.isComplete)
                .help(section.isComplete ? "Copy this section’s diff" : "Truncated preview: open the file in your editor")
        }
        .padding(.horizontal, Spacing.l).padding(.vertical, Spacing.s)
        .background(Material.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func copyPatch() {
        PlatformClipboard.copy(section.patch)
    }
}

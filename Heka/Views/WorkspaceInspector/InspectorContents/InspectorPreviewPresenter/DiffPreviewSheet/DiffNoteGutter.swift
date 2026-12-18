#if os(macOS)
import SwiftUI

struct DiffNoteGutter: ViewModifier {
    @Environment(DiffNotes.self) private var notes: DiffNotes?

    @State private var isHovering = false

    let site: DiffNoteSite?
    let section: GitDiffSection
    let line: GitDiffLine?

    func body(content: Content) -> some View {
        content
            .onHover { isHovering = $0 }
            .overlay(alignment: .leading) {
                if isHovering, let notes, let site, let line, let anchor = site.anchor(for: line) {
                    Button {
                        notes.annotate(anchor, text: line.text, quote: section.noteQuote(endingAt: line.id), in: site.worktree)
                    } label: {
                        Image(systemName: "plus.square.fill").foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.borderless)
                    .help("Add a note on this line")
                    .accessibilityLabel("Add a note on this line")
                }
            }
    }
}
#endif

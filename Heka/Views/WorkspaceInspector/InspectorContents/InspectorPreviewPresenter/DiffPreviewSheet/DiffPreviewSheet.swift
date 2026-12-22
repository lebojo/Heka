import SwiftUI

struct DiffPreviewSheet: View {
    @AppStorage("diffLayout") private var layout: DiffLayout = .unified
    @AppStorage("diffIntraLineHighlight") private var highlightsChanges = true
    @AppStorage("diffContent") private var content: DiffContent = .diff

    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPaneEmbedded) private var isPaneEmbedded
    #if os(macOS)
    @Environment(DiffNotes.self) private var notes: DiffNotes?
    @Environment(\.inspectedWorktree) private var worktree
    #endif

    @State private var visibleRows = DiffVisibleRows()

    let preview: DiffPreview
    let source: any InspectorSource

    private var diff: GitDiff { preview.diff }
    private var showsRendered: Bool { preview.rendering.isSupported && content == .rendered }
    private var noteWorktree: InspectedWorktree? {
        #if os(macOS)
        notes != nil && source.canWriteRepository && !showsRendered && preview.review == nil ? worktree : nil
        #else
        nil
        #endif
    }
    private var focus: DiffFocus? {
        guard let review = preview.review, let line = review.focusLine else { return nil }
        return diff.focus(on: line, side: review.side)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(diff.path).font(.headline).lineLimit(1).truncationMode(.middle).help(diff.path)
                    if let section = diff.onlySection {
                        DiffStats(additions: section.additions, deletions: section.deletions)
                    }
                }
                .padding(.trailing, Spacing.xl + Spacing.xs).frame(maxWidth: .infinity, alignment: .leading)
                if preview.rendering.isSupported {
                    Picker("Diff Content", selection: $content) {
                        ForEach(DiffContent.allCases) { item in
                            Label(item.title, systemImage: item.symbol).help(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if !showsRendered {
                    Toggle(isOn: $highlightsChanges) {
                        Label("Highlight Changes", systemImage: "highlighter")
                    }
                    .toggleStyle(.button).labelStyle(.iconOnly)
                    .help("Highlight the changed parts of each line")
                    Picker("Diff Layout", selection: $layout) {
                        ForEach(DiffLayout.allCases) { item in
                            Label(item.title, systemImage: item.symbol).tag(item)
                        }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                #if os(macOS)
                if let notes, let noteWorktree {
                    DiffNotesToolbar(notes: notes, worktree: noteWorktree, preview: preview, source: source)
                }
                #endif
                if !isPaneEmbedded { Button("Close") { dismiss() }.keyboardShortcut(.cancelAction) }
            }.padding()
            Divider()
            if let review = preview.review {
                DiffReviewBanner(thread: review)
                Divider()
            }
            if showsRendered {
                DiffRenderedFile(rendering: preview.rendering)
            } else if diff.sections.isEmpty {
                ContentUnavailableView("No Diff", systemImage: "doc.text.magnifyingglass",
                                       description: Text("No diff available for this file."))
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                            ForEach(diff.sections) { section in
                                Section {
                                    DiffSectionRows(section: section, layout: layout, digits: diff.lineNumberDigits,
                                                    highlightsChanges: highlightsChanges,
                                                    focus: focus.flatMap { $0.section == section.kind ? $0.target(in: layout) : nil },
                                                    site: noteWorktree.map { DiffNoteSite(worktree: $0, path: diff.path, kind: section.kind) })
                                } header: {
                                    DiffSectionHeader(section: section)
                                }
                            }
                        }.scrollTargetLayout().textSelection(.enabled)
                    }
                    .onScrollTargetVisibilityChange(idType: DiffRowID.self) { visibleRows.ids = $0 }
                    .id(layout)
                    .background(Color.surface)
                    .task {
                        guard let focus else { return }
                        proxy.scrollTo(DiffRowID(section: focus.section, index: focus.target(in: layout)), anchor: .center)
                    }
                    .onChange(of: layout) { old, new in
                        guard let row = diff.firstRow(of: visibleRows.ids, from: old, to: new) else { return }
                        Task { proxy.scrollTo(row, anchor: .top) }
                    }
                }
            }
        }
        .previewSheetFrame(.diff)
    }
}

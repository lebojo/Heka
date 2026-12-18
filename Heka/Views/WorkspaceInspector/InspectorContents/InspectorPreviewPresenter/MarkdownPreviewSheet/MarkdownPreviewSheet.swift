import SwiftUI

struct MarkdownPreviewSheet: View {
    @AppStorage("markdownEditorMode") private var mode: MarkdownEditorMode = .preview

    @Environment(\.dismiss) private var dismiss
    @Environment(UnsavedEdits.self) private var unsavedEdits: UnsavedEdits?

    @State private var text: String
    @State private var savedText: String
    @State private var isTruncated: Bool
    @State private var isConfirmingClose = false
    @State private var isResolvingConflict = false
    @State private var closesAfterSave = false
    @State private var saveError: String?

    let preview: MarkdownFilePreview
    let root: String?
    let source: any InspectorSource
    let edits: PaneEdits?

    private var isEditable: Bool { source.canEditFiles && !isTruncated }
    private var isDirty: Bool { text != savedText }
    private var images: MarkdownImageScope? {
        source.canOpenLocalFiles ? MarkdownImageScope(document: preview.url, root: root.map { URL(fileURLWithPath: $0) }) : nil
    }
    private var shownMode: MarkdownEditorMode { isEditable ? mode : .preview }

    var body: some View {
        VStack(spacing: 0) {
            MarkdownSheetHeader(title: preview.title, isDirty: isDirty, isEditable: isEditable,
                                url: preview.url, source: source, save: { Task { await save() } }, close: requestClose)
            Divider()
            if isTruncated {
                TruncatedFileNotice()
                Divider()
            }
            MarkdownEditor(text: $text, mode: shownMode, images: images)
        }
        .previewSheetFrame(.markdown)
        .interactiveDismissDisabled(isDirty)
        .onChange(of: isDirty) { if edits == nil { unsavedEdits?.mark(preview.id, isDirty: isDirty) } }
        .onChange(of: text) {
            record()
            edits?.focus()
        }
        .onChange(of: savedText) { record() }
        .onDisappear { if edits == nil { unsavedEdits?.mark(preview.id, isDirty: false) } }
        .confirmationDialog("Save changes to “\(preview.title)”?", isPresented: $isConfirmingClose, titleVisibility: .visible) {
            Button("Save") { Task { await saveAndClose() } }
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes will be lost if you don’t save them.") }
        .confirmationDialog("“\(preview.title)” changed on disk", isPresented: $isResolvingConflict, titleVisibility: .visible) {
            Button("Overwrite") { Task { await overwrite() } }
            Button("Reload", role: .destructive) { Task { await reload() } }
            Button("Cancel", role: .cancel) { closesAfterSave = false }
        } message: { Text("Another app changed this file since you opened it. Reload it to discard your changes, or overwrite it with your version.") }
        .alert("Couldn’t Save File", isPresented: $saveError.isPresent) {
            Button("OK") { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    init(preview: MarkdownFilePreview, root: String?, source: any InspectorSource, edits: PaneEdits? = nil) {
        self.preview = preview
        self.root = root
        self.source = source
        self.edits = edits
        let restored = edits.flatMap { $0.buffers.entry(for: $0.paneID) }
        _text = State(initialValue: restored?.text ?? preview.text)
        _savedText = State(initialValue: restored?.saved ?? preview.text)
        _isTruncated = State(initialValue: preview.isTruncated)
    }

    private func record() {
        edits?.buffers.record(text: text, saved: savedText, for: edits?.paneID ?? preview.id)
    }

    private func requestClose() {
        if isDirty { isConfirmingClose = true } else { dismiss() }
    }

    private func saveAndClose() async {
        closesAfterSave = true
        if await save() { dismiss() }
    }

    private func overwrite() async {
        if await save(overwriting: true), closesAfterSave { dismiss() }
    }

    @discardableResult
    private func save(overwriting: Bool = false) async -> Bool {
        guard isEditable, isDirty else { return true }
        let content = text
        do {
            try await source.writeTextFile(content, to: preview.url, replacing: overwriting ? nil : savedText)
            savedText = content
            return true
        } catch TextFileWriteError.changedOnDisk {
            isResolvingConflict = true
            return false
        } catch {
            closesAfterSave = false
            saveError = TextFileSaveFailure.message(for: error, file: preview.title)
            return false
        }
    }

    private func reload() async {
        closesAfterSave = false
        do {
            let content = try await source.textContent(preview.url)
            text = content.text
            savedText = content.text
            isTruncated = content.isTruncated
        } catch {
            saveError = error.localizedDescription
        }
    }
}

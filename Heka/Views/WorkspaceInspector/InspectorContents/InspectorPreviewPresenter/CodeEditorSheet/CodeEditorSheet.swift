#if os(macOS)
import SwiftUI

struct CodeEditorSheet: View {
    @AppStorage("editorVimMode") private var isVimEnabled = false

    @Environment(\.dismiss) private var dismiss
    @Environment(SettingsStore.self) private var settings
    @Environment(UnsavedEdits.self) private var unsavedEdits: UnsavedEdits?

    @State private var buffer: EditorBuffer
    @State private var isTruncated: Bool
    @State private var changedOnDisk = false
    @State private var diskProblem: String?
    @State private var isConfirmingClose = false
    @State private var isResolvingConflict = false
    @State private var closesAfterSave = false
    @State private var saveError: String?
    @State private var navigator: CodeNavigator?
    @State private var references: ReferenceResults?
    @State private var destination: EditorDestination?

    let preview: TextPreview
    let source: any InspectorSource
    let isReadOnly: Bool

    private var language: EditorLanguage? { preview.url.flatMap(EditorLanguage.of) }
    private var fileURL: URL { preview.url ?? URL(fileURLWithPath: "/") }
    private var isEditable: Bool { source.canEditFiles && !isTruncated && !isReadOnly }

    var body: some View {
        VStack(spacing: 0) {
            CodeEditorHeader(buffer: buffer, title: preview.title, isEditable: isEditable, url: fileURL, source: source,
                             save: { Task { await save() } }, close: requestClose)
            Divider()
            CodeEditorNotices(isTruncated: isTruncated, changedOnDisk: changedOnDisk, diskProblem: diskProblem,
                              reload: { Task { await reload() } }, dismissChange: { changedOnDisk = false })
            CodeEditorView(buffer: buffer, language: language, isEditable: isEditable, font: settings.terminal.nsFont)
            if let references {
                Divider()
                ReferencesPanel(title: references.title, rows: references.rows, omitted: references.omitted,
                                select: { go(to: $0.url, line: $0.line, column: $0.column, isReadOnly: $0.isReadOnly) }, close: { self.references = nil })
            }
            Divider()
            CodeEditorStatusBar(buffer: buffer, language: language, navigator: navigator)
        }
        .previewSheetFrame(.text)
        .interactiveDismissDisabled(buffer.isDirty)
        .task { await watchFile() }
        .onChange(of: isVimEnabled, initial: true) { buffer.setVim(isVimEnabled) }
        .onChange(of: buffer.vimCommand) { _, command in
            guard let command else { return }
            Task { await run(command.event) }
        }
        .onChange(of: buffer.isDirty) { unsavedEdits?.mark(preview.id, isDirty: buffer.isDirty) }
        .onChange(of: buffer.navigationRequest) { _, request in
            guard let request else { return }
            Task { await navigate(request) }
        }
        .onDisappear {
            unsavedEdits?.mark(preview.id, isDirty: false)
            let navigator = navigator
            Task { await navigator?.close() }
        }
        .sheet(item: $destination) { CodeEditorDestinationSheet(destination: $0, source: source) }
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

    init(preview: TextPreview, source: any InspectorSource, location: (line: Int, column: Int)? = nil, isReadOnly: Bool = false) {
        self.preview = preview
        self.source = source
        self.isReadOnly = isReadOnly
        let buffer = EditorBuffer(content: preview.content)
        buffer.initialLocation = location
        _buffer = State(initialValue: buffer)
        _isTruncated = State(initialValue: preview.content.isTruncated)
    }

    private func codeNavigator() -> CodeNavigator {
        if let navigator { return navigator }
        let created = CodeNavigator(url: fileURL, language: language, supportsNavigation: source.supportsCodeNavigation(at: fileURL), buffer: buffer)
        buffer.navigator = created
        navigator = created
        return created
    }

    private func navigate(_ request: NavigationRequest) async {
        let navigator = codeNavigator()
        switch request.kind {
        case .definition:
            let found = await navigator.definition(at: request.offset)
            if found.count > 1 { await show(found, title: "Definitions", navigator: navigator) } else if let location = found.first { open(location, navigator: navigator) }
        case .references:
            await show(await navigator.references(at: request.offset), title: "References", navigator: navigator)
        case .hover:
            if let markdown = await navigator.hover(at: request.offset) { buffer.hover = HoverInfo(markdown: markdown, offset: request.offset) }
        }
    }

    private func show(_ locations: [LSPLocation], title: LocalizedStringKey, navigator: CodeNavigator) async {
        guard !locations.isEmpty else { return }
        let found = await ReferenceRow.rows(for: locations, root: navigator.root, source: source)
        references = ReferenceResults(title: title, rows: found.rows, omitted: found.omitted)
    }

    private func open(_ location: LSPLocation, navigator: CodeNavigator) {
        let inside = navigator.isInsideWorktree(location.url)
        go(to: location.url, line: location.range.start.line + 1, column: location.range.start.character + 1, isReadOnly: !inside)
    }

    private func go(to url: URL, line: Int, column: Int, isReadOnly: Bool) {
        if url.standardizedFileURL == fileURL.standardizedFileURL {
            buffer.initialLocation = (line, column)
            buffer.placeInitialLocation()
        } else {
            destination = EditorDestination(url: url, line: line, column: column, isReadOnly: isReadOnly)
        }
    }

    private func run(_ event: VimEvent) async {
        switch event {
        case .write: await save()
        case .quit(let force): if force { dismiss() } else { requestClose() }
        case .writeAndQuit: await saveAndClose()
        }
    }

    private func requestClose() {
        if buffer.isDirty { isConfirmingClose = true } else { dismiss() }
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
        guard isEditable, let url = preview.url else { return true }
        switch await buffer.save(to: url, source: source, overwriting: overwriting) {
        case .saved:
            changedOnDisk = false
            return true
        case .unchanged:
            return true
        case .conflict:
            isResolvingConflict = true
            return false
        case .failed(let message):
            closesAfterSave = false
            saveError = message
            return false
        }
    }

    private func reload() async {
        closesAfterSave = false
        guard let url = preview.url else { return }
        do {
            let content = try await source.editableTextContent(url)
            isTruncated = content.isTruncated
            buffer.reload(content)
            changedOnDisk = false
            diskProblem = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func watchFile() async {
        guard let url = preview.url else { return }
        for await _ in await source.fileChanges(url).dropFirst() {
            do {
                let content = try await source.editableTextContent(url)
                diskProblem = nil
                guard buffer.isDiskChange(content) else { continue }
                if buffer.isDirty {
                    changedOnDisk = true
                } else {
                    isTruncated = content.isTruncated
                    buffer.reload(content)
                }
            } catch is CancellationError {
                return
            } catch {
                diskProblem = error.localizedDescription
            }
        }
    }
}
#endif

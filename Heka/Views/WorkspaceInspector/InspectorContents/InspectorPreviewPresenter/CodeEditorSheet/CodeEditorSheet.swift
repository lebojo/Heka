#if os(macOS)
import SwiftUI

private enum PendingNavigation {
    case open(EditorDestination)
    case back
}

private struct ServerConsent {
    let request: NavigationRequest
    let spec: LanguageServerSpec
    let root: URL
}

struct CodeEditorSheet: View {
    @AppStorage("editorVimMode") private var isVimEnabled = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPaneEmbedded) private var isPaneEmbedded
    @Environment(\.workspaceVisible) private var workspaceVisible
    @Environment(SettingsStore.self) private var settings
    @Environment(UnsavedEdits.self) private var unsavedEdits: UnsavedEdits?

    @State private var holder = EditorBufferHolder()
    @State private var isTruncated: Bool
    @State private var changedOnDisk = false
    @State private var notifiedDiskText: String?
    @State private var diskProblem: String?
    @State private var isConfirmingClose = false
    @State private var pendingNavigation: PendingNavigation?
    @State private var isResolvingConflict = false
    @State private var closesAfterSave = false
    @State private var saveError: String?
    @State private var navigator: CodeNavigator?
    @State private var references: ReferenceResults?
    @State private var hasWatched = false
    @State private var consent: ServerConsent?
    @State private var serverHint: String?

    let preview: TextPreview
    let root: String?
    let source: any InspectorSource
    let edits: PaneEdits?
    let navigation: EditorNavigation
    let isReadOnly: Bool
    let location: EditorDestination?

    private var buffer: EditorBuffer { holder.resolve(makeBuffer) }
    private var language: EditorLanguage? { preview.url.flatMap(EditorLanguage.of) }
    private var fileURL: URL { preview.url ?? URL(fileURLWithPath: "/") }
    private var isEditable: Bool { source.canEditFiles && !isTruncated && !isReadOnly }
    private var serverRoot: URL? { root.map { URL(fileURLWithPath: $0) } }
    private var isConfirmingNavigation: Binding<Bool> {
        Binding(get: { pendingNavigation != nil }, set: { if !$0 { pendingNavigation = nil } })
    }
    private var origin: EditorDestination {
        EditorDestination(url: fileURL, line: buffer.position.line, column: buffer.position.column, isReadOnly: isReadOnly)
    }

    var body: some View {
        VStack(spacing: 0) {
            CodeEditorHeader(buffer: buffer, title: preview.title, isEditable: isEditable, canGoBack: navigation.canGoBack, url: fileURL, source: source,
                             back: { request(.back) }, save: { Task { await save() } }, close: requestClose)
            Divider()
            CodeEditorNotices(isTruncated: isTruncated, changedOnDisk: changedOnDisk, diskProblem: diskProblem,
                              reload: { Task { await reload() } }, dismissChange: { changedOnDisk = false })
            CodeEditorView(buffer: buffer, language: language, isEditable: isEditable, font: settings.terminal.nsFont, focus: { edits?.focus() })
            if let references {
                Divider()
                ReferencesPanel(title: references.title, rows: references.rows, omitted: references.omitted,
                                select: { go(to: $0.url, line: $0.line, column: $0.column, isReadOnly: $0.isReadOnly) }, close: { self.references = nil })
            }
            Divider()
            CodeEditorStatusBar(buffer: buffer, language: language, navigator: navigator, hint: serverHint)
        }
        .previewSheetFrame(.text)
        .interactiveDismissDisabled(buffer.isDirty)
        .task(id: workspaceVisible) { if workspaceVisible { await watchFile() } }
        .task {
            changedOnDisk = buffer.startsOutOfDate
            guard navigator == nil, let serverRoot, source.supportsCodeNavigation(at: fileURL), settings.languageServers.allows(serverRoot),
                  CodeNavigator.hasRunningServer(for: fileURL, language: language, root: serverRoot) else { return }
            _ = codeNavigator()
        }
        .onChange(of: isVimEnabled, initial: true) { buffer.setVim(isVimEnabled) }
        .onChange(of: buffer.vimCommand) { _, command in
            guard let command else { return }
            Task { await run(command.event) }
        }
        .onChange(of: buffer.isDirty) { if edits == nil { unsavedEdits?.mark(preview.id, isDirty: buffer.isDirty) } }
        .onChange(of: buffer.navigationRequest) { _, request in
            guard let request else { return }
            Task { await navigate(request) }
        }
        .onDisappear {
            if edits == nil { unsavedEdits?.mark(preview.id, isDirty: false) }
            let closing = navigator
            navigator = nil
            buffer.navigator = nil
            Task { await closing?.close() }
        }
        .confirmationDialog("Save changes to “\(preview.title)”?", isPresented: $isConfirmingClose, titleVisibility: .visible) {
            Button("Save") { Task { await saveAndClose() } }
            Button("Discard Changes", role: .destructive) { dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes will be lost if you don’t save them.") }
        .confirmationDialog("Save changes to “\(preview.title)” before leaving it?", isPresented: isConfirmingNavigation, titleVisibility: .visible) {
            Button("Save") { Task { await saveThenNavigate(pendingNavigation) } }
            Button("Discard Changes", role: .destructive) { proceed() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your changes will be lost if you don’t save them.") }
        .confirmationDialog("“\(preview.title)” changed on disk", isPresented: $isResolvingConflict, titleVisibility: .visible) {
            Button("Overwrite") { Task { await overwrite() } }
            Button("Reload", role: .destructive) { Task { await reload() } }
            Button("Cancel", role: .cancel) { closesAfterSave = false }
        } message: { Text("Another app changed this file since you opened it. Reload it to discard your changes, or overwrite it with your version.") }
        .confirmationDialog("Start the \(consent?.spec.name ?? "") language server?", isPresented: $consent.isPresent, titleVisibility: .visible) {
            if let pending = consent {
                Button("Allow for This Project") { Task { await allowServer(pending) } }
                Button("Not Now", role: .cancel) { declineServer(pending) }
            }
        } message: {
            Text("Code navigation starts \(consent?.spec.commandNames ?? "") in “\(consent?.root.path ?? "")”. A language server can run code from this project, such as build scripts and plugins. Allow it only for projects you trust. You can reset this in Settings → General.")
        }
        .alert("Couldn’t Save File", isPresented: $saveError.isPresent) {
            Button("OK") { saveError = nil }
        } message: { Text(saveError ?? "") }
    }

    init(preview: TextPreview, root: String?, source: any InspectorSource, location: EditorDestination? = nil, edits: PaneEdits? = nil,
         navigation: EditorNavigation, isReadOnly: Bool? = nil) {
        self.preview = preview
        self.root = root
        self.source = source
        self.edits = edits
        self.navigation = navigation
        self.isReadOnly = isReadOnly ?? location?.isReadOnly ?? false
        self.location = location
        _isTruncated = State(initialValue: preview.content.isTruncated)
    }

    private func makeBuffer() -> EditorBuffer {
        let restored = edits.flatMap { $0.buffers.entry(for: $0.paneID) }
        let created = EditorBuffer(content: preview.content, restored: restored)
        created.recorder = edits.map { PaneEditRecorder(edits: $0) }
        created.initialLocation = location.map { ($0.line, $0.column) }
        return created
    }

    private func codeNavigator() -> CodeNavigator {
        if let navigator { return navigator }
        let created = CodeNavigator(url: fileURL, language: language, root: serverRoot, supportsNavigation: source.supportsCodeNavigation(at: fileURL), buffer: buffer)
        buffer.navigator = created
        navigator = created
        return created
    }

    private func navigate(_ request: NavigationRequest) async {
        if let pending = unapprovedServer(for: request) {
            consent = pending
            return
        }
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

    private func unapprovedServer(for request: NavigationRequest) -> ServerConsent? {
        guard source.supportsCodeNavigation(at: fileURL), let spec = language.flatMap(LanguageServerSpec.of) else { return nil }
        let root = CodeNavigator.resolvedRoot(of: fileURL, root: serverRoot)
        return settings.languageServers.allows(root) ? nil : ServerConsent(request: request, spec: spec, root: root)
    }

    private func allowServer(_ pending: ServerConsent) async {
        serverHint = nil
        settings.languageServers.allow(pending.root)
        await navigate(pending.request)
    }

    private func declineServer(_ pending: ServerConsent) {
        serverHint = String(localized: "Code navigation is off: the \(pending.spec.name) language server is not allowed for this project. Use Go to Definition to be asked again.")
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

    private func go(to location: URL, line: Int, column: Int, isReadOnly: Bool) {
        let url = navigator?.rebased(location) ?? location
        if url.standardizedFileURL == fileURL.standardizedFileURL {
            buffer.initialLocation = (line, column)
            buffer.placeInitialLocation()
        } else {
            request(.open(EditorDestination(url: url, line: line, column: column, isReadOnly: isReadOnly)))
        }
    }

    private func request(_ navigation: PendingNavigation) {
        if edits == nil, buffer.isDirty { pendingNavigation = navigation } else { perform(navigation) }
    }

    private func perform(_ pending: PendingNavigation) {
        switch pending {
        case .open(let destination): navigation.open(destination, origin)
        case .back: navigation.back()
        }
    }

    private func proceed() {
        guard let pending = pendingNavigation else { return }
        pendingNavigation = nil
        perform(pending)
    }

    private func saveThenNavigate(_ pending: PendingNavigation?) async {
        guard let pending, await save() else { return }
        perform(pending)
    }

    private func run(_ event: VimEvent) async {
        switch event {
        case .write: await save()
        case .quit(let force): if isPaneEmbedded { announcePaneClose() } else if force { dismiss() } else { requestClose() }
        case .writeAndQuit:
            if isPaneEmbedded {
                if await save() { announcePaneClose() }
            } else {
                await saveAndClose()
            }
        }
    }

    private func announcePaneClose() {
        buffer.vim?.notify(String(localized: "This editor is a pane: close it with the × in its header."))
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
            notifiedDiskText = nil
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
            notifiedDiskText = nil
            diskProblem = nil
        } catch {
            saveError = TextFileSaveFailure.message(for: error, file: preview.title)
        }
    }

    private func watchFile() async {
        guard let root, let url = preview.url, !FilePane.path(of: url, in: root).hasPrefix("/") else { return }
        defer { hasWatched = true }
        for await _ in RepositoryFeed.shared.changes(at: root, source: source).dropFirst(hasWatched ? 0 : 1) {
            guard !buffer.isSaving else { continue }
            do {
                let content = try await source.editableTextContent(url)
                diskProblem = nil
                guard buffer.isDiskChange(content) else { continue }
                if buffer.isDirty {
                    if content.text != notifiedDiskText {
                        notifiedDiskText = content.text
                        changedOnDisk = true
                    }
                } else {
                    isTruncated = content.isTruncated
                    buffer.reload(content)
                }
            } catch is CancellationError {
                return
            } catch {
                diskProblem = TextFileSaveFailure.category(of: error) == .missing
                    ? String(localized: "This file was moved or deleted. Copy your text before closing if you want to keep it.")
                    : String(localized: "Couldn’t check this file for changes: \(error.localizedDescription)")
            }
        }
    }
}
#endif

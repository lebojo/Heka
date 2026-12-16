#if os(macOS)
import AppKit
import Observation

@MainActor @Observable final class EditorBuffer {
    enum SaveOutcome {
        case saved, unchanged, conflict
        case failed(String)
    }

    struct Position: Equatable {
        var line = 1
        var column = 1
    }

    private(set) var isDirty = false
    private(set) var position = Position()
    private(set) var lineCount = 1
    private(set) var format: TextFileFormat
    private(set) var diskText: String
    private var savedText: String { didSet { savedLength = savedText.utf16.count } }
    private var savedLength: Int
    private var cachedIndex: LineIndex?
    private var announcedEdits = 0
    private var capturedText: String?

    var navigationRequest: NavigationRequest?
    var hover: HoverInfo?
    var vimCommand: VimCommand?
    private(set) var vim: VimEngine?

    @ObservationIgnored weak var textView: CodeTextView?
    @ObservationIgnored weak var navigator: CodeNavigator?
    @ObservationIgnored var initialLocation: (line: Int, column: Int)?

    let initialText: String

    init(content: TextContent) {
        let format = TextFileFormat(content.text)
        self.format = format
        let normalized = format.normalized(content.text)
        diskText = content.text
        savedText = normalized
        savedLength = normalized.utf16.count
        initialText = normalized
    }

    var text: String { textView?.string ?? capturedText ?? savedText }

    func captureText() {
        capturedText = textView?.string
        textView = nil
    }

    func lineIndex() -> LineIndex {
        let length = textView?.textStorage?.length ?? savedLength
        if let cachedIndex, cachedIndex.length == length { return cachedIndex }
        let index = LineIndex((textView?.textStorage?.mutableString ?? NSMutableString(string: savedText)) as NSString)
        cachedIndex = index
        return index
    }

    func didEdit() {
        if announcedEdits == 0 { cachedIndex = nil }
        announcedEdits = 0
        refreshDirty()
        refreshPosition()
    }

    func didMoveSelection() {
        refreshPosition()
    }

    func setVim(_ enabled: Bool) {
        guard enabled != (vim != nil) else { return }
        vim = enabled ? VimEngine() : nil
    }

    func request(_ kind: NavigationRequest.Kind, at offset: Int) {
        navigationRequest = NavigationRequest(kind: kind, offset: offset)
    }

    func willEdit(_ range: NSRange, replacement: String) {
        navigator?.willChange(range, replacement: replacement)
        announcedEdits += 1
        cachedIndex?.replace(range, with: replacement as NSString)
    }

    func placeInitialLocation() {
        guard let initialLocation, let textView else { return }
        self.initialLocation = nil
        let index = lineIndex()
        let start = index.offset(ofLine: min(max(initialLocation.line, 1), index.count)) ?? 0
        textView.goToLocation(start + max(initialLocation.column - 1, 0))
    }

    func goToLine(_ number: Int) -> Bool {
        let index = lineIndex()
        guard let offset = index.offset(ofLine: number), let textView else { return false }
        textView.setSelectedRange(NSRange(location: offset, length: 0))
        textView.scrollRangeToVisible(NSRange(location: offset, length: 0))
        textView.window?.makeFirstResponder(textView)
        return true
    }

    func save(to url: URL, source: any InspectorSource, overwriting: Bool = false) async -> SaveOutcome {
        guard overwriting || isDirty else { return .unchanged }
        let normalized = text
        let output = format.restored(normalized)
        do {
            try await source.writeTextFile(output, to: url, replacing: overwriting ? nil : diskText)
        } catch TextFileWriteError.changedOnDisk {
            return .conflict
        } catch {
            return .failed(error.localizedDescription)
        }
        diskText = output
        savedText = normalized
        refreshDirty()
        navigator?.saved()
        return .saved
    }

    func reload(_ content: TextContent) {
        format = TextFileFormat(content.text)
        diskText = content.text
        savedText = format.normalized(content.text)
        textView?.replaceAll(with: savedText)
        navigator?.replaced(with: savedText)
        cachedIndex = nil
        announcedEdits = 0
        isDirty = false
        refreshPosition()
    }

    func isDiskChange(_ content: TextContent) -> Bool {
        content.text != diskText
    }

    private func refreshDirty() {
        guard let storage = textView?.textStorage else { isDirty = false; return }
        isDirty = storage.length != savedLength || !storage.mutableString.isEqual(to: savedText)
    }

    private func refreshPosition() {
        guard let textView else { return }
        let index = lineIndex()
        let location = textView.selectedRange().location
        let line = index.line(at: location)
        position = Position(line: line, column: location - (index.offset(ofLine: line) ?? 0) + 1)
        lineCount = index.count
    }
}
#endif

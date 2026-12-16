#if os(macOS)
import SwiftUI
import AppKit

struct CodeEditorView: NSViewRepresentable {
    let buffer: EditorBuffer
    let language: EditorLanguage?
    let isEditable: Bool
    let font: NSFont
    let focus: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(buffer: buffer, language: language)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = CodeTextView.make()
        textView.delegate = context.coordinator
        textView.string = buffer.startText
        textView.indentation = buffer.format.indentation
        textView.commentPrefix = language?.commentPrefix
        buffer.textView = textView
        textView.didBecomeFirstResponder = focus
        textView.onVimEvent = { [weak buffer] event in buffer?.vimCommand = VimCommand(event: event) }
        if language != nil {
            textView.navigate = { [weak buffer] kind, offset in buffer?.request(kind, at: offset) }
        }
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.drawsBackground = true
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        let ruler = LineNumberRuler(scrollView: scrollView, textView: textView, buffer: buffer)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        context.coordinator.attach(textView: textView, scrollView: scrollView)
        apply(to: textView, scrollView: scrollView)
        textView.applyTabStops()
        buffer.didEdit()
        DispatchQueue.main.async { buffer.placeInitialLocation() }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? CodeTextView else { return }
        apply(to: textView, scrollView: scrollView)
        context.coordinator.highlight()
        context.coordinator.show(buffer.hover, in: textView)
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    private func apply(to textView: CodeTextView, scrollView: NSScrollView) {
        if textView.font != font { textView.font = font }
        textView.isEditable = isEditable
        textView.vim = isEditable ? buffer.vim : nil
        textView.isSelectable = true
        let foreground = NSColor(Color.textPrimary)
        if textView.textColor != foreground {
            textView.textColor = foreground
            textView.insertionPointColor = NSColor(Color.accentColor)
            scrollView.backgroundColor = NSColor(Color.surface)
            textView.backgroundColor = NSColor(Color.surface)
            textView.typingAttributes = [.font: font, .foregroundColor: foreground]
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate, NSPopoverDelegate {
        private let buffer: EditorBuffer
        private let language: EditorLanguage?
        private weak var textView: CodeTextView?
        private weak var scrollView: NSScrollView?
        private var scrollObserver: (any NSObjectProtocol)?
        private var popover: NSPopover?
        private var shownHover: UUID?
        private var highlighted: NSRange?
        private var editedRange: NSRange?
        private var lineCount = 1
        private var highlightTask: Task<Void, Never>?

        init(buffer: EditorBuffer, language: EditorLanguage?) {
            self.buffer = buffer
            self.language = language
        }

        func attach(textView: CodeTextView, scrollView: NSScrollView) {
            self.textView = textView
            self.scrollView = scrollView
            scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView,
                                                                    queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrolled() }
            }
            DispatchQueue.main.async { [weak self] in self?.highlight() }
        }

        func detach() {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
            scrollObserver = nil
            highlightTask?.cancel()
            if buffer.textView === textView { buffer.captureText() }
        }

        func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
            guard let replacement = replacementString else { return true }
            buffer.willEdit(affectedCharRange, replacement: replacement)
            editedRange = NSRange(location: affectedCharRange.location, length: (replacement as NSString).length)
            return true
        }

        func show(_ hover: HoverInfo?, in textView: CodeTextView) {
            guard hover?.id != shownHover else { return }
            shownHover = hover?.id
            let previous = popover
            popover = nil
            previous?.close()
            guard let hover, let layoutManager = textView.layoutManager, let storage = textView.textStorage, storage.length > 0 else { return }
            let glyph = layoutManager.glyphIndexForCharacter(at: min(hover.offset, storage.length - 1))
            var rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textView.textContainer!)
            rect.origin.y += textView.textContainerOrigin.y
            rect.origin.x += textView.textContainerOrigin.x
            let popover = NSPopover()
            popover.behavior = .transient
            popover.delegate = self
            popover.contentViewController = NSHostingController(rootView: HoverPopoverView(markdown: hover.markdown))
            popover.show(relativeTo: rect, of: textView, preferredEdge: .maxY)
            self.popover = popover
        }

        func popoverDidClose(_ notification: Notification) {
            guard notification.object as? NSPopover === popover else { return }
            popover = nil
            shownHover = nil
            buffer.hover = nil
        }

        func textDidChange(_ notification: Notification) {
            buffer.didEdit()
            highlightEditedLines()
            scheduleHighlight()
            if buffer.lineCount != lineCount {
                lineCount = buffer.lineCount
                scrollView?.verticalRulerView?.needsDisplay = true
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            buffer.didMoveSelection()
            textView?.refreshCurrentLine()
        }

        private func highlightEditedLines() {
            guard let language, let editedRange, let layoutManager = textView?.layoutManager, let storage = textView?.textStorage else { return }
            self.editedRange = nil
            let text = storage.mutableString as NSString
            let edited = NSIntersectionRange(editedRange, NSRange(location: 0, length: text.length))
            let lines = text.lineRange(for: edited)
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: lines)
            for token in SyntaxHighlighter.tokens(in: text, visible: lines, language: language) {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: token.kind.nsColor, forCharacterRange: token.range)
            }
        }

        private func scheduleHighlight() {
            highlightTask?.cancel()
            highlightTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                self?.highlighted = nil
                self?.highlight()
            }
        }

        func highlight() {
            guard let textView, let scrollView, let layoutManager = textView.layoutManager, let container = textView.textContainer,
                  let storage = textView.textStorage else { return }
            let text = storage.mutableString as NSString
            let visibleRect = scrollView.contentView.bounds
            let glyphs = layoutManager.glyphRange(forBoundingRect: visibleRect, in: container)
            let visible = layoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            let shown = NSIntersectionRange(visible, NSRange(location: 0, length: text.length))
            if let highlighted, NSEqualRanges(NSIntersectionRange(highlighted, shown), shown) { return }
            let lines = SyntaxHighlighter.margin(in: text, around: shown)
            guard lines.length > 0 else { return }
            highlighted = lines
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: lines)
            guard let language else { return }
            for token in SyntaxHighlighter.tokens(in: text, visible: lines, language: language) {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: token.kind.nsColor, forCharacterRange: token.range)
            }
        }

        private func scrolled() {
            highlight()
            scrollView?.verticalRulerView?.needsDisplay = true
        }
    }
}

private extension SessionCodeTokens.Kind {
    var nsColor: NSColor {
        switch self {
        case .comment: NSColor(Color.textSecondary)
        case .string: NSColor(Color.codeString)
        case .number: NSColor(Color.codeNumber)
        case .keyword: NSColor(Color.codeKeyword)
        case .addition: NSColor(Color.success)
        case .deletion: NSColor(Color.danger)
        }
    }
}
#endif

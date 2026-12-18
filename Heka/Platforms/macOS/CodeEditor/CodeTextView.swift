#if os(macOS)
import AppKit

final class CodeTextView: NSTextView {
    var indentation: TextFileFormat.Indentation = .spaces(4)
    var commentPrefix: String?
    var vim: VimEngine? {
        didSet { needsDisplay = true }
    }
    var didBecomeFirstResponder: (() -> Void)?
    var onVimEvent: (@MainActor (VimEvent) -> Void)?
    var navigate: (@MainActor (NavigationRequest.Kind, Int) -> Void)?
    private var shownLineRect: NSRect?
    private var vimCursor: Int?
    private var vimSelection = NSRange(location: 0, length: 0)
    var currentLineColor = NSColor.unemphasizedSelectedContentBackgroundColor.withAlphaComponent(0.35)

    static func make() -> CodeTextView {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        layout.allowsNonContiguousLayout = true
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        layout.addTextContainer(container)
        let view = CodeTextView(frame: .zero, textContainer: container)
        view.isRichText = false
        view.allowsUndo = true
        view.isHorizontallyResizable = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width, .height]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.isGrammarCheckingEnabled = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        return view
    }

    func applyTabStops() {
        guard let width = font?.maximumAdvancement.width, let storage = textStorage else { return }
        let style = NSMutableParagraphStyle()
        style.tabStops = []
        style.defaultTabInterval = width * CGFloat(indentation.width)
        defaultParagraphStyle = style
        typingAttributes[.paragraphStyle] = style
        storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
    }

    func replaceAll(with text: String) {
        let selection = selectedRange()
        string = text
        applyTabStops()
        setSelectedRange(NSRange(location: min(selection.location, textStorage?.length ?? 0), length: 0))
        didChangeText()
        undoManager?.removeAllActions()
    }

    func apply(_ edit: TextEdit) {
        guard isEditable, shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
        didChangeText()
        setSelectedRange(edit.selection)
    }

    func goToLocation(_ location: Int) {
        let target = NSRange(location: min(location, textStorage?.length ?? 0), length: 0)
        setSelectedRange(target)
        scrollRangeToVisible(target)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { didBecomeFirstResponder?() }
        return accepted
    }

    override func keyDown(with event: NSEvent) {
        guard let vim, !hasMarkedText(), let key = VimKey(event) else { return super.keyDown(with: event) }
        let result = vim.handle(key, in: self)
        result.events.forEach { onVimEvent?($0) }
        if !result.isHandled { super.keyDown(with: event) }
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        guard let vim, vim.mode != .insert, let width = font?.maximumAdvancement.width else {
            return super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)
        }
        var block = rect
        block.size.width = width
        if flag {
            color.withAlphaComponent(0.5).setFill()
            block.fill()
        } else {
            setNeedsDisplay(block, avoidAdditionalLayout: true)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard let navigate, flags == .command || flags == .option else { return super.mouseDown(with: event) }
        navigate(flags == .command ? .definition : .hover, characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard navigate != nil else { return menu }
        let offset = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
        let items: [(String, NavigationRequest.Kind)] = [(String(localized: "Go to Definition"), .definition),
                                                          (String(localized: "Find References"), .references),
                                                          (String(localized: "Show Documentation"), .hover)]
        for (position, item) in items.enumerated() {
            let entry = NSMenuItem(title: item.0, action: #selector(navigateFromMenu(_:)), keyEquivalent: "")
            entry.target = self
            entry.tag = offset
            entry.representedObject = item.1
            menu?.insertItem(entry, at: position)
        }
        menu?.insertItem(.separator(), at: items.count)
        return menu
    }

    @objc private func navigateFromMenu(_ sender: NSMenuItem) {
        guard let kind = sender.representedObject as? NavigationRequest.Kind else { return }
        navigate?(kind, sender.tag)
    }

    override func insertTab(_ sender: Any?) {
        apply(.indent(storageText, selection: selectedRange(), indentation: indentation))
    }

    override func insertBacktab(_ sender: Any?) {
        apply(.outdent(storageText, selection: selectedRange(), indentation: indentation))
    }

    override func insertNewline(_ sender: Any?) {
        guard selectedRange().length == 0 else { return super.insertNewline(sender) }
        apply(.newline(storageText, at: selectedRange().location, indentation: indentation, colonOpensBlock: commentPrefix == "#"))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        let key = event.charactersIgnoringModifiers ?? ""
        if let vim, flags.isEmpty, event.keyCode == 53, vim.mode != .normal || vim.commandLine != nil || !vim.pending.isEmpty {
            keyDown(with: event)
            return true
        }
        if flags == .command, key == "/" {
            guard let commentPrefix else { NSSound.beep(); return true }
            apply(.toggleComment(storageText, selection: selectedRange(), prefix: commentPrefix))
            return true
        }
        guard let action = findAction(key: key, flags: flags) else { return super.performKeyEquivalent(with: event) }
        let item = NSMenuItem()
        item.tag = action.rawValue
        performTextFinderAction(item)
        return true
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let line = currentLineRect() else { return }
        currentLineColor.setFill()
        line.intersection(rect).fill()
    }

    func refreshCurrentLine() {
        let line = currentLineRect()
        for rect in [shownLineRect, line].compactMap({ $0 }) { setNeedsDisplay(rect) }
        shownLineRect = line
    }

    private func currentLineRect() -> NSRect? {
        guard let layoutManager, let storage = textStorage else { return nil }
        let location = selectedRange().location
        var line: NSRect
        if location >= storage.length, layoutManager.extraLineFragmentRect != .zero {
            line = layoutManager.extraLineFragmentRect
        } else if storage.length > 0 {
            let glyph = layoutManager.glyphIndexForCharacter(at: min(location, storage.length - 1))
            line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        } else {
            return nil
        }
        line.origin.x = 0
        line.size.width = bounds.width
        line.origin.y += textContainerOrigin.y
        return line
    }

    private var storageText: NSString { (textStorage?.mutableString ?? NSMutableString()) as NSString }

    private func findAction(key: String, flags: NSEvent.ModifierFlags) -> NSTextFinder.Action? {
        switch (flags, key) {
        case (.command, "f"): .showFindInterface
        case ([.command, .option], "f"), ([.command, .option], "ƒ"): .showReplaceInterface
        case (.command, "g"): .nextMatch
        case ([.command, .shift], "g"), ([.command, .shift], "G"): .previousMatch
        default: nil
        }
    }
}

extension CodeTextView: VimBuffer {
    var text: NSString { storageText }

    var cursor: Int {
        get { vimCursor.flatMap { selectedRange() == vimSelection ? $0 : nil } ?? selectedRange().location }
        set {
            goToLocation(newValue)
            vimCursor = min(max(newValue, 0), textStorage?.length ?? 0)
            vimSelection = selectedRange()
        }
    }

    var selection: NSRange {
        get { selectedRange() }
        set {
            setSelectedRange(newValue)
            vimSelection = selectedRange()
        }
    }

    func replace(_ range: NSRange, with string: String) {
        guard isEditable, shouldChangeText(in: range, replacementString: string) else { return }
        textStorage?.replaceCharacters(in: range, with: string)
        didChangeText()
    }

    func undo() { undoManager?.undo() }
    func redo() { undoManager?.redo() }
}

extension VimKey {
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function])
        if flags.contains(.command) || flags.contains(.option) { return nil }
        if flags.contains(.control) {
            switch event.charactersIgnoringModifiers {
            case "r": self = .control("r")
            case "[": self = .escape
            default: return nil
            }
            return
        }
        switch event.keyCode {
        case 53: self = .escape
        case 36, 76: self = .enter
        case 51: self = .backspace
        default:
            guard let characters = event.characters, characters.count == 1, let first = characters.unicodeScalars.first,
                  !(0xF700...0xF8FF).contains(first.value), first.value >= 0x20 || first.value == 0x09 else { return nil }
            self = .character(characters.first ?? " ")
        }
    }
}
#endif

import Foundation
import Observation

@MainActor @Observable final class VimEngine {
    private static let maximumCount = 100_000

    private enum Prefix: Equatable {
        case go
        case find(Character)
        case object(Character)
    }

    private enum MotionKind {
        case exclusive, inclusive, linewise
    }

    private struct Motion {
        let target: Int
        let kind: MotionKind
        var keepsColumn = false
    }

    private struct Register {
        var text = ""
        var isLinewise = false
    }

    private(set) var mode = VimMode.normal
    private(set) var commandLine: String?
    private(set) var pending = ""
    private(set) var message: String?

    func notify(_ text: String) { message = text }

    private var count: Int?
    private var operatorCount: Int?
    private var pendingOperator: Character?
    private var prefix: Prefix?
    private var register = Register()
    private var lastFind: (kind: Character, character: Character)?
    private var lastSearch: (pattern: String, forward: Bool)?
    private var column: Int?
    private var anchor = 0
    private var log: [VimKey] = []
    private var lastChange: [VimKey] = []
    private var didChange = false
    private var isUnrepeatable = false
    private var isReplaying = false
    private var events: [VimEvent] = []

    var status: String {
        if let commandLine { return commandLine }
        return mode.title + (pending.isEmpty ? "" : "  " + pending)
    }

    func reset() {
        mode = .normal
        commandLine = nil
        clearPending()
    }

    func handle(_ key: VimKey, in buffer: some VimBuffer) -> VimResult {
        events = []
        message = nil
        let handled: Bool
        if commandLine != nil { handled = handleCommandLine(key, buffer) }
        else if mode == .insert { handled = handleInsert(key, buffer) }
        else { handled = handleCommand(key, buffer) }
        return VimResult(isHandled: handled, events: events)
    }

    private func clearPending() {
        count = nil
        operatorCount = nil
        pendingOperator = nil
        prefix = nil
        pending = ""
    }

    private var isIdle: Bool { mode == .normal && pendingOperator == nil && prefix == nil && count == nil && commandLine == nil }

    private func finishCommandIfIdle() {
        guard isIdle else { return }
        if didChange, !isReplaying, !log.isEmpty, !isUnrepeatable { lastChange = log }
        log = []
        didChange = false
        isUnrepeatable = false
    }

    private func record(_ key: VimKey) {
        if !isReplaying { log.append(key) }
    }

    private func handleInsert(_ key: VimKey, _ buffer: some VimBuffer) -> Bool {
        record(key)
        switch key {
        case .escape:
            mode = .normal
            buffer.cursor = max(VimText.lineStart(buffer.text, buffer.cursor), VimText.previous(buffer.text, buffer.cursor))
            buffer.selection = NSRange(location: buffer.cursor, length: 0)
            finishCommandIfIdle()
            return true
        case .character(let character) where isReplaying:
            insert(String(character), buffer)
            return true
        case .enter where isReplaying:
            insert("\n", buffer)
            return true
        case .backspace where isReplaying:
            let start = VimText.previous(buffer.text, buffer.cursor)
            if buffer.cursor > 0 { buffer.replace(NSRange(location: start, length: buffer.cursor - start), with: ""); buffer.cursor = start }
            return true
        default:
            return false
        }
    }

    private func insert(_ string: String, _ buffer: some VimBuffer) {
        let location = buffer.cursor
        buffer.replace(NSRange(location: location, length: 0), with: string)
        buffer.cursor = location + string.utf16.count
    }

    private func startInsert(at location: Int, _ buffer: some VimBuffer) {
        mode = .insert
        didChange = true
        pendingOperator = nil
        prefix = nil
        count = nil
        operatorCount = nil
        pending = ""
        buffer.cursor = location
        buffer.selection = NSRange(location: location, length: 0)
    }

    private func clamp(_ index: Int, _ text: NSString) -> Int {
        var position = min(max(index, 0), text.length)
        if position >= text.length, text.length > 0 {
            position = text.length - 1
            if text.character(at: position) == 0x0A { return VimText.lastCharacter(text, position) }
            return VimText.previous(text, text.length)
        }
        if position < text.length, text.character(at: position) == 0x0A, position > VimText.lineStart(text, position) {
            position = VimText.previous(text, position)
        }
        return position
    }

    private func finishMotion(_ buffer: some VimBuffer) {
        buffer.cursor = clamp(buffer.cursor, buffer.text)
        updateSelection(buffer)
    }

    private func updateSelection(_ buffer: some VimBuffer) {
        let text = buffer.text
        switch mode {
        case .visual:
            let lower = min(anchor, buffer.cursor), upper = max(anchor, buffer.cursor)
            buffer.selection = NSRange(location: lower, length: min(VimText.next(text, upper), text.length) - lower)
        case .visualLine:
            let lower = VimText.lineStart(text, min(anchor, buffer.cursor))
            buffer.selection = NSRange(location: lower, length: VimText.lineEndWithBreak(text, max(anchor, buffer.cursor)) - lower)
        default:
            buffer.selection = NSRange(location: buffer.cursor, length: 0)
        }
    }

    private func handleCommand(_ key: VimKey, _ buffer: some VimBuffer) -> Bool {
        record(key)
        defer { finishCommandIfIdle() }
        if case .escape = key {
            if mode.isVisual { mode = .normal; updateSelection(buffer) }
            clearPending()
            return true
        }
        guard case .character(let character) = key else { return handleControl(key, buffer) }
        pending.append(character)
        if let prefix { return resolve(prefix, character, buffer) }
        if let digit = character.wholeNumberValue, digit > 0 || count != nil, character.isASCII {
            count = min((count ?? 0) * 10 + digit, Self.maximumCount)
            return true
        }
        return dispatch(character, buffer)
    }

    private func handleControl(_ key: VimKey, _ buffer: some VimBuffer) -> Bool {
        switch key {
        case .control("r"):
            buffer.redo()
            finishMotion(buffer)
            clearPending()
            return true
        case .enter, .backspace:
            clearPending()
            return true
        default:
            return false
        }
    }

    private var effectiveCount: Int { min((operatorCount ?? 1) * (count ?? 1), Self.maximumCount) }

    private func done(_ buffer: some VimBuffer) {
        clearPending()
        updateSelection(buffer)
    }

    private func lineTotal(_ text: NSString, _ index: LineIndex) -> Int {
        text.length > 0 && text.character(at: text.length - 1) == 0x0A ? max(index.count - 1, 1) : index.count
    }

    private func dispatch(_ key: Character, _ buffer: some VimBuffer) -> Bool {
        let text = buffer.text
        let n = effectiveCount
        switch key {
        case "d", "c", "y":
            return operatorKey(key, buffer)
        case "i", "a":
            guard pendingOperator != nil || mode.isVisual else { return insertCommand(key, buffer) }
            prefix = .object(key)
        case "g":
            prefix = .go
        case "f", "F", "t", "T":
            prefix = .find(key)
        case "h", "j", "k", "l", "w", "b", "e", "0", "^", "$", "G", "n", "N", ";", ",":
            guard let motion = motion(key, buffer) else { done(buffer); return true }
            return apply(motion, buffer)
        case "x":
            if mode.isVisual { return operate("d", over: selectionRange(buffer), buffer) }
            let end = (0..<n).reduce(buffer.cursor) { position, _ in min(VimText.next(text, position), VimText.lineEnd(text, buffer.cursor)) }
            return operate("d", over: (NSRange(location: buffer.cursor, length: end - buffer.cursor), false), buffer)
        case "s":
            let end = (0..<n).reduce(buffer.cursor) { position, _ in min(VimText.next(text, position), VimText.lineEnd(text, buffer.cursor)) }
            return operate("c", over: (NSRange(location: buffer.cursor, length: end - buffer.cursor), false), buffer)
        case "D", "C":
            let lastLine = (0..<(n - 1)).reduce(buffer.cursor) { position, _ in VimText.lineEndWithBreak(text, position) }
            let end = VimText.lineEnd(text, lastLine)
            return operate(key == "D" ? "d" : "c", over: (NSRange(location: buffer.cursor, length: max(end - buffer.cursor, 0)), false), buffer)
        case "Y":
            return operate("y", over: linesRange(from: buffer.cursor, count: n, text), buffer)
        case "p", "P":
            paste(after: key == "p", count: n, buffer)
        case "u":
            buffer.undo()
            mode = .normal
            finishMotion(buffer)
            done(buffer)
        case ".":
            replay(buffer)
        case "o", "O":
            return openLine(below: key == "o", buffer)
        case "A":
            startInsert(at: VimText.lineEnd(text, buffer.cursor), buffer)
        case "I":
            startInsert(at: VimText.firstNonBlank(text, buffer.cursor), buffer)
        case "v", "V":
            let target: VimMode = key == "v" ? .visual : .visualLine
            if mode == target { mode = .normal } else { if !mode.isVisual { anchor = buffer.cursor }; mode = target }
            done(buffer)
        case ":", "/", "?":
            commandLine = String(key)
        default:
            done(buffer)
        }
        return true
    }

    private func insertCommand(_ key: Character, _ buffer: some VimBuffer) -> Bool {
        let text = buffer.text
        let atLineEnd = buffer.cursor >= text.length || text.character(at: buffer.cursor) == 0x0A
        startInsert(at: key == "a" && !atLineEnd ? VimText.next(text, buffer.cursor) : buffer.cursor, buffer)
        return true
    }

    private func openLine(below: Bool, _ buffer: some VimBuffer) -> Bool {
        if mode.isVisual {
            let other = anchor
            anchor = buffer.cursor
            buffer.cursor = other
            updateSelection(buffer)
            return true
        }
        let text = buffer.text
        let start = VimText.lineStart(text, buffer.cursor)
        let indentEnd = VimText.firstNonBlank(text, buffer.cursor)
        let indent = text.substring(with: NSRange(location: start, length: indentEnd - start))
        if below {
            let end = VimText.lineEnd(text, buffer.cursor)
            buffer.replace(NSRange(location: end, length: 0), with: "\n" + indent)
            startInsert(at: end + 1 + indent.utf16.count, buffer)
        } else {
            buffer.replace(NSRange(location: start, length: 0), with: indent + "\n")
            startInsert(at: start + indent.utf16.count, buffer)
        }
        return true
    }

    private func operatorKey(_ key: Character, _ buffer: some VimBuffer) -> Bool {
        if mode.isVisual { return operate(key, over: selectionRange(buffer), buffer) }
        if pendingOperator == key {
            return operate(key, over: linesRange(from: buffer.cursor, count: effectiveCount, buffer.text), buffer)
        }
        guard pendingOperator == nil else { done(buffer); return true }
        pendingOperator = key
        operatorCount = count
        count = nil
        return true
    }

    private func selectionRange(_ buffer: some VimBuffer) -> (NSRange, Bool) {
        (buffer.selection, mode == .visualLine)
    }

    private func linesRange(from cursor: Int, count: Int, _ text: NSString) -> (NSRange, Bool) {
        let start = VimText.lineStart(text, cursor)
        var end = VimText.lineEndWithBreak(text, cursor)
        for _ in 1..<max(count, 1) where end < text.length { end = VimText.lineEndWithBreak(text, end) }
        return (NSRange(location: start, length: end - start), true)
    }

    private func resolve(_ prefix: Prefix, _ character: Character, _ buffer: some VimBuffer) -> Bool {
        self.prefix = nil
        let text = buffer.text
        switch prefix {
        case .go:
            guard character == "g" else { done(buffer); return true }
            return apply(lineMotion(hasCountValue ? effectiveCount : 1, buffer), buffer)
        case .find(let kind):
            lastFind = (kind, character)
            guard let target = VimText.find(text, kind: kind, character: character, count: effectiveCount, from: buffer.cursor, repeating: false) else {
                done(buffer)
                message = String(localized: "Character not found.")
                return true
            }
            return apply(Motion(target: target, kind: kind == "f" || kind == "t" ? .inclusive : .exclusive), buffer)
        case .object(let kind):
            guard let range = object(kind == "a", character, buffer) else { done(buffer); return true }
            if mode.isVisual {
                anchor = range.location
                buffer.cursor = max(range.location, VimText.previous(text, NSMaxRange(range)))
                done(buffer)
                return true
            }
            guard let op = pendingOperator else { done(buffer); return true }
            return operate(op, over: (range, false), buffer)
        }
    }

    private func object(_ around: Bool, _ character: Character, _ buffer: some VimBuffer) -> NSRange? {
        let text = buffer.text
        switch character {
        case "w": return VimText.wordObject(text, at: buffer.cursor, around: around)
        case "\"", "'", "`": return VimText.quoteObject(text, at: buffer.cursor, quote: character, around: around)
        case "(", ")", "b": return VimText.bracketObject(text, at: buffer.cursor, open: "(", close: ")", around: around)
        case "{", "}", "B": return VimText.bracketObject(text, at: buffer.cursor, open: "{", close: "}", around: around)
        case "[", "]": return VimText.bracketObject(text, at: buffer.cursor, open: "[", close: "]", around: around)
        case "<", ">": return VimText.bracketObject(text, at: buffer.cursor, open: "<", close: ">", around: around)
        default: return nil
        }
    }

    private func lineMotion(_ line: Int?, _ buffer: some VimBuffer) -> Motion {
        let text = buffer.text
        let index = LineIndex(text)
        let total = lineTotal(text, index)
        let number = min(max(line ?? total, 1), total)
        return Motion(target: VimText.firstNonBlank(text, index.offset(ofLine: number) ?? 0), kind: .linewise)
    }

    private func motion(_ key: Character, _ buffer: some VimBuffer) -> Motion? {
        let text = buffer.text
        let cursor = buffer.cursor
        let n = effectiveCount
        let operating = pendingOperator != nil || mode.isVisual
        switch key {
        case "h":
            let start = VimText.lineStart(text, cursor)
            let target = (0..<n).reduce(cursor) { position, _ in max(VimText.previous(text, position), start) }
            return target == cursor && !operating ? nil : Motion(target: target, kind: .exclusive)
        case "l":
            let limit = operating ? VimText.lineEnd(text, cursor) : VimText.lastCharacter(text, cursor)
            let target = (0..<n).reduce(cursor) { position, _ in min(VimText.next(text, position), limit) }
            return target == cursor && !operating ? nil : Motion(target: target, kind: .exclusive)
        case "j", "k":
            return vertical(down: key == "j", n, buffer)
        case "w":
            if pendingOperator == "c", cursor < text.length, VimText.characterClass(text.character(at: cursor)) != 0 {
                let end = (1..<max(n, 1)).reduce(VimText.endOfCurrentWord(text, from: cursor)) { position, _ in VimText.wordEnd(text, from: position) }
                return Motion(target: end, kind: .inclusive)
            }
            return Motion(target: (0..<n).reduce(cursor) { position, _ in VimText.wordForward(text, from: position) }, kind: .exclusive)
        case "b":
            return Motion(target: (0..<n).reduce(cursor) { position, _ in VimText.wordBack(text, from: position) }, kind: .exclusive)
        case "e":
            return Motion(target: (0..<n).reduce(cursor) { position, _ in VimText.wordEnd(text, from: position) }, kind: .inclusive)
        case "0":
            return Motion(target: VimText.lineStart(text, cursor), kind: .exclusive)
        case "^":
            return Motion(target: VimText.firstNonBlank(text, cursor), kind: .exclusive)
        case "$":
            let line = (1..<max(n, 1)).reduce(cursor) { position, _ in VimText.lineEndWithBreak(text, position) }
            column = Int.max
            return Motion(target: VimText.lastCharacter(text, min(line, text.length)), kind: .inclusive, keepsColumn: true)
        case "G":
            return lineMotion(hasCountValue ? n : nil, buffer)
        case ";", ",":
            guard let find = lastFind else { return nil }
            let kinds: [Character: Character] = ["f": "F", "F": "f", "t": "T", "T": "t"]
            let kind = key == ";" ? find.kind : kinds[find.kind] ?? find.kind
            guard let target = VimText.find(text, kind: kind, character: find.character, count: n, from: cursor, repeating: true) else { return nil }
            return Motion(target: target, kind: kind == "f" || kind == "t" ? .inclusive : .exclusive)
        case "n", "N":
            guard let search = lastSearch else { return nil }
            return searchMotion(search.pattern, forward: key == "n" ? search.forward : !search.forward, buffer)
        default:
            return nil
        }
    }

    private var hasCountValue: Bool { operatorCount != nil || count != nil }

    private func searchMotion(_ pattern: String, forward: Bool, _ buffer: some VimBuffer) -> Motion? {
        guard let target = VimText.search(buffer.text, pattern: pattern, from: buffer.cursor, forward: forward) else {
            message = String(localized: "Pattern not found: \(pattern)")
            return nil
        }
        return Motion(target: target, kind: .exclusive)
    }

    private func vertical(down: Bool, _ n: Int, _ buffer: some VimBuffer) -> Motion? {
        let text = buffer.text
        let index = LineIndex(text)
        let total = lineTotal(text, index)
        let current = index.line(at: buffer.cursor) - 1
        let target = min(max(down ? current + n : current - n, 0), total - 1)
        guard target != current else { return nil }
        let wanted = column ?? (buffer.cursor - VimText.lineStart(text, buffer.cursor))
        column = wanted
        let start = index.offset(ofLine: target + 1) ?? 0
        let length = VimText.lineEnd(text, start) - start
        let offset = wanted == Int.max ? max(length - 1, 0) : min(wanted, max(length - 1, 0))
        return Motion(target: start + offset, kind: .linewise, keepsColumn: true)
    }

    private func apply(_ motion: Motion, _ buffer: some VimBuffer) -> Bool {
        if !motion.keepsColumn { column = nil }
        if let op = pendingOperator {
            return operate(op, over: range(for: motion, buffer), buffer)
        }
        buffer.cursor = motion.target
        finishMotion(buffer)
        done(buffer)
        return true
    }

    private func range(for motion: Motion, _ buffer: some VimBuffer) -> (NSRange, Bool) {
        let text = buffer.text
        let lower = min(buffer.cursor, motion.target), upper = max(buffer.cursor, motion.target)
        switch motion.kind {
        case .linewise:
            let start = VimText.lineStart(text, lower)
            return (NSRange(location: start, length: VimText.lineEndWithBreak(text, upper) - start), true)
        case .inclusive:
            let end = upper < text.length && text.character(at: upper) != 0x0A ? VimText.next(text, upper) : upper
            return (NSRange(location: lower, length: end - lower), false)
        case .exclusive:
            var end = upper
            if end > lower, end < text.length, VimText.lineStart(text, end) == end, VimText.lineStart(text, lower) != end {
                end = max(lower, end - 1)
            }
            return (NSRange(location: lower, length: end - lower), false)
        }
    }

    private func operate(_ op: Character, over target: (NSRange, Bool), _ buffer: some VimBuffer) -> Bool {
        let text = buffer.text
        var (range, linewise) = target
        let wasVisual = mode.isVisual
        let originalCursor = buffer.cursor
        var yanked = text.substring(with: range)
        if linewise, !yanked.hasSuffix("\n") { yanked += "\n" }
        if !yanked.isEmpty { register = Register(text: yanked, isLinewise: linewise) }
        mode = .normal
        if !wasVisual { didChange = didChange || op != "y" } else { log = []; isUnrepeatable = true }
        switch op {
        case "y":
            let start = VimText.lineStart(text, originalCursor)
            if linewise, !wasVisual {
                let column = originalCursor - start
                buffer.cursor = range.location < start ? range.location + min(column, max(VimText.lineEnd(text, range.location) - range.location - 1, 0)) : originalCursor
            } else {
                buffer.cursor = range.location
            }
            finishMotion(buffer)
        case "d":
            if linewise, NSMaxRange(range) == text.length, text.length > 0, text.character(at: text.length - 1) != 0x0A, range.location > 0 {
                range = NSRange(location: range.location - 1, length: range.length + 1)
            }
            buffer.replace(range, with: "")
            buffer.cursor = range.location
            if linewise { buffer.cursor = VimText.firstNonBlank(buffer.text, min(range.location, buffer.text.length)) }
            finishMotion(buffer)
        default:
            if linewise {
                let content = range.length - (text.substring(with: range).hasSuffix("\n") ? 1 : 0)
                buffer.replace(NSRange(location: range.location, length: content), with: "")
            } else {
                buffer.replace(range, with: "")
            }
            startInsert(at: range.location, buffer)
            return true
        }
        done(buffer)
        return true
    }

    private func paste(after: Bool, count n: Int, _ buffer: some VimBuffer) {
        defer { done(buffer) }
        guard !register.text.isEmpty else { message = String(localized: "Nothing to paste."); return }
        didChange = true
        if mode.isVisual {
            let replaced = (buffer.selection, mode == .visualLine)
            let saved = register
            mode = .normal
            var range = replaced.0
            buffer.replace(range, with: "")
            range.length = 0
            register = saved
            let remaining = buffer.text
            let atLineEnd = range.location >= remaining.length || remaining.character(at: range.location) == 0x0A
            let appends = atLineEnd && range.location > VimText.lineStart(remaining, range.location)
            buffer.cursor = appends ? VimText.previous(remaining, range.location) : range.location
            paste(after: appends, count: n, buffer, linewise: saved.isLinewise)
            return
        }
        paste(after: after, count: n, buffer, linewise: register.isLinewise)
    }

    private func paste(after: Bool, count n: Int, _ buffer: some VimBuffer, linewise: Bool) {
        let text = buffer.text
        let content = String(repeating: register.text, count: n)
        if linewise {
            let atEnd = after && VimText.lineEndWithBreak(text, buffer.cursor) >= text.length && (text.length == 0 || text.character(at: text.length - 1) != 0x0A)
            let position = after ? VimText.lineEndWithBreak(text, buffer.cursor) : VimText.lineStart(text, buffer.cursor)
            let inserted = atEnd ? "\n" + String(content.dropLast()) : content
            buffer.replace(NSRange(location: position, length: 0), with: inserted)
            buffer.cursor = VimText.firstNonBlank(buffer.text, position + (atEnd ? 1 : 0))
        } else {
            let onCharacter = buffer.cursor < text.length && text.character(at: buffer.cursor) != 0x0A
            let position = after && onCharacter ? VimText.next(text, buffer.cursor) : buffer.cursor
            buffer.replace(NSRange(location: position, length: 0), with: content)
            buffer.cursor = max(position, VimText.previous(buffer.text, position + content.utf16.count))
        }
        finishMotion(buffer)
    }

    private func replay(_ buffer: some VimBuffer) {
        guard !isReplaying, !lastChange.isEmpty else { done(buffer); return }
        let keys = lastChange
        isReplaying = true
        clearPending()
        for key in keys { _ = process(key, buffer) }
        isReplaying = false
        if mode == .insert { mode = .normal }
        didChange = false
        log = []
        done(buffer)
    }

    private func process(_ key: VimKey, _ buffer: some VimBuffer) -> Bool {
        if commandLine != nil { return handleCommandLine(key, buffer) }
        if mode == .insert { return handleInsert(key, buffer) }
        return handleCommand(key, buffer)
    }

    private func handleCommandLine(_ key: VimKey, _ buffer: some VimBuffer) -> Bool {
        record(key)
        defer { finishCommandIfIdle() }
        guard var line = commandLine else { return false }
        switch key {
        case .character(let character):
            line.append(character)
            commandLine = line
        case .backspace:
            line.removeLast()
            commandLine = line.isEmpty ? nil : line
            if line.isEmpty { clearPending() }
        case .escape:
            commandLine = nil
            clearPending()
        case .enter:
            commandLine = nil
            execute(line, buffer)
        case .control:
            break
        }
        return true
    }

    private func execute(_ line: String, _ buffer: some VimBuffer) {
        let body = String(line.dropFirst())
        if line.hasPrefix("/") || line.hasPrefix("?") {
            let forward = line.hasPrefix("/")
            let pattern = body.isEmpty ? (lastSearch?.pattern ?? "") : body
            lastSearch = (pattern, forward)
            if let motion = searchMotion(pattern, forward: forward, buffer) { _ = apply(motion, buffer) } else { done(buffer) }
            return
        }
        let command = body.trimmingCharacters(in: .whitespaces)
        if mode.isVisual { mode = .normal }
        if let number = Int(command) {
            buffer.cursor = lineMotion(number, buffer).target
            finishMotion(buffer)
        } else {
            switch command {
            case "w", "write": events.append(.write)
            case "q", "quit": events.append(.quit(force: false))
            case "q!", "quit!": events.append(.quit(force: true))
            case "wq", "x", "xit": events.append(.writeAndQuit)
            case "": break
            default: message = String(localized: "Not an editor command: \(command)")
            }
        }
        done(buffer)
    }
}

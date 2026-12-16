import Foundation

@main struct EditorTests {
    static func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
        if !value() { throw NSError(domain: "FAIL: " + message, code: 1) }
    }

    static func main() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        try fileFormat()
        try edits()
        try lineIndex()
        try incrementalLineIndex()
        try saveFailures()
        try trail()
        try highlighting()
        try performance()
    }

    static func fileFormat() throws {
        let crlf = TextFileFormat("a\r\nb\r\n")
        try require(crlf.lineEnding == .crlf && crlf.normalized("a\r\nb\r\n") == "a\nb\n" && crlf.restored("a\nb\n") == "a\r\nb\r\n",
                    "CRLF files are edited as LF and saved back as CRLF")
        try require(TextFileFormat("a\nb\r\n").lineEnding == .lf && TextFileFormat("a\r\nb\n").lineEnding == .lf, "Mixed line endings are left untouched")
        try require(TextFileFormat("").lineEnding == .lf && TextFileFormat("one line").lineEnding == .lf, "A file without a line break uses LF")
        try require(TextFileFormat("x\n\tindented\n\tmore\n").indentation == .tabs, "Tab indentation is detected")
        try require(TextFileFormat("x\n  a\n    b\n  c\n").indentation == .spaces(2), "Two-space indentation is detected")
        try require(TextFileFormat("x\n    a\n        b\n").indentation == .spaces(4), "Four-space indentation is detected")
        try require(TextFileFormat("no indentation\n").indentation == .spaces(4), "Four spaces by default")
        try require(TextFileFormat("a\n\n").normalized("a\n\n") == "a\n\n", "The final newline is preserved")
        print("PASS text file format")
    }

    static func apply(_ edit: TextEdit, to text: String) -> (String, NSRange) {
        (NSString(string: text).replacingCharacters(in: edit.range, with: edit.replacement), edit.selection)
    }

    static func edits() throws {
        let spaces = TextFileFormat.Indentation.spaces(4)
        let (soft, caret) = apply(.indent("ab" as NSString, selection: NSRange(location: 1, length: 0), indentation: spaces), to: "ab")
        try require(soft == "a   b" && caret == NSRange(location: 4, length: 0), "Tab inserts spaces up to the next stop")
        let (hard, _) = apply(.indent("ab" as NSString, selection: NSRange(location: 1, length: 0), indentation: .tabs), to: "ab")
        try require(hard == "a\tb", "Tab inserts a tab in tab-indented files")
        let text = "one\ntwo\n\nfour\n"
        let (indented, selection) = apply(.indent(text as NSString, selection: NSRange(location: 0, length: 8), indentation: spaces), to: text)
        try require(indented == "    one\n    two\n\nfour\n" && selection == NSRange(location: 0, length: 15), "Indenting a selection indents each line")
        let (blankKept, _) = apply(.indent(text as NSString, selection: NSRange(location: 0, length: 9), indentation: spaces), to: text)
        try require(blankKept == "    one\n    two\n\nfour\n", "A selection ending after a line break leaves the next line alone")
        let (outdented, _) = apply(.outdent("    a\n  b\n\tc\nd" as NSString, selection: NSRange(location: 0, length: 14), indentation: spaces), to: "    a\n  b\n\tc\nd")
        try require(outdented == "a\nb\nc\nd", "Outdenting removes up to one indentation unit per line")
        let (commented, _) = apply(.toggleComment("a\n  b\n\nc" as NSString, selection: NSRange(location: 0, length: 8), prefix: "//"), to: "a\n  b\n\nc")
        try require(commented == "// a\n  // b\n\n// c", "Comment toggling keeps indentation and skips blank lines")
        let (uncommented, _) = apply(.toggleComment("// a\n  // b" as NSString, selection: NSRange(location: 0, length: 11), prefix: "//"), to: "// a\n  // b")
        try require(uncommented == "a\n  b", "Toggling commented lines removes the markers")
        let (mixed, _) = apply(.toggleComment("// a\nb" as NSString, selection: NSRange(location: 0, length: 6), prefix: "//"), to: "// a\nb")
        try require(mixed == "// // a\n// b", "Toggling a mix comments every line")
        let (newline, position) = apply(.newline("    foo {" as NSString, at: 9, indentation: spaces), to: "    foo {")
        try require(newline == "    foo {\n        " && position.location == 18, "Return keeps the indentation and adds one after an opening brace")
        let (colon, _) = apply(.newline("if x:" as NSString, at: 5, indentation: spaces, colonOpensBlock: true), to: "if x:")
        let (prose, _) = apply(.newline("Note:" as NSString, at: 5, indentation: spaces), to: "Note:")
        try require(colon == "if x:\n    " && prose == "Note:\n", "A colon opens a block only where the language uses it")
        let (plain, _) = apply(.newline("\tfoo" as NSString, at: 4, indentation: .tabs), to: "\tfoo")
        try require(plain == "\tfoo\n\t", "Return keeps tab indentation")
        let (emoji, _) = apply(.toggleComment("😀 x" as NSString, selection: NSRange(location: 0, length: 0), prefix: "#"), to: "😀 x")
        try require(emoji == "# 😀 x", "Editing works on UTF-16 text with emoji")
        let (caretComment, caretAfter) = apply(.toggleComment("  foo" as NSString, selection: NSRange(location: 4, length: 0), prefix: "//"), to: "  foo")
        try require(caretComment == "  // foo" && caretAfter == NSRange(location: 7, length: 0), "Commenting a line with only a caret keeps the caret instead of selecting the line")
        let (caretOutdent, caretOutdented) = apply(.outdent("    ab" as NSString, selection: NSRange(location: 1, length: 0), indentation: spaces), to: "    ab")
        try require(caretOutdent == "ab" && caretOutdented == NSRange(location: 0, length: 0), "Outdenting with a caret keeps an empty selection")
        print("PASS text edits")
    }

    static func lineIndex() throws {
        let text = "a\n\nccc\n😀\nlast" as NSString
        let index = LineIndex(text)
        try require(index.count == 5 && index.line(at: 0) == 1 && index.line(at: 2) == 2 && index.line(at: 3) == 3 && index.line(at: 8) == 4
                    && index.line(at: text.length) == 5, "Offsets map to line numbers")
        try require(index.offset(ofLine: 4) == 7 && index.offset(ofLine: 6) == nil && index.offset(ofLine: 0) == nil, "Line numbers map to offsets")
        try require(LineIndex("" as NSString).count == 1 && LineIndex("a\n" as NSString).count == 2, "A trailing newline starts an empty last line")
        print("PASS line index")
    }

    static func incrementalLineIndex() throws {
        var generator = SystemRandomNumberGenerator()
        let alphabet = ["a", "b\n", "\n", "😀", "cd\n\n", "é"]
        var text = NSMutableString(string: "one\ntwo\n\nthree 😀\nfour")
        var index = LineIndex(text)
        for step in 0..<2_000 {
            let location = Int.random(in: 0...text.length, using: &generator)
            let length = Int.random(in: 0...min(6, text.length - location), using: &generator)
            let replacement = (0..<Int.random(in: 0...3, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! }.joined() as NSString
            let range = NSRange(location: location, length: length)
            index.replace(range, with: replacement)
            text.replaceCharacters(in: range, with: replacement as String)
            let rebuilt = LineIndex(text)
            try require(index.starts == rebuilt.starts && index.length == rebuilt.length, "An incremental update equals a rebuild (step \(step))")
        }
        text = NSMutableString(string: String(repeating: "    let value = compute(\"text\", 42) // trailing comment\n", count: 20_000))
        index = LineIndex(text)
        let clock = ContinuousClock()
        var samples: [Double] = []
        for step in 0..<400 {
            let range = NSRange(location: (step * 2_731) % text.length, length: 0)
            let time = clock.measure {
                index.replace(range, with: "x")
            }
            text.replaceCharacters(in: range, with: "x")
            samples.append(Double(time.components.attoseconds) / 1e15)
        }
        samples.sort()
        let rebuild = clock.measure { _ = LineIndex(text) }
        let rebuildMilliseconds = Double(rebuild.components.attoseconds) / 1e15
        print("BENCH typing in a 20,000-line file: incremental line index median \(samples[200]) ms, p95 \(samples[380]) ms, full rebuild \(rebuildMilliseconds) ms")
        try require(samples[380] < 1.0 && samples[200] < samples[380] + 0.001, "Updating the line index per keystroke stays under 1 ms (p95)")
        print("PASS incremental line index")
    }

    static func saveFailures() throws {
        let posix = { (code: Int32) in NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        try require(TextFileSaveFailure.category(of: posix(ENOSPC)) == .diskFull && TextFileSaveFailure.category(of: CocoaError(.fileWriteOutOfSpace)) == .diskFull, "Disk full")
        try require(TextFileSaveFailure.category(of: posix(EACCES)) == .permission && TextFileSaveFailure.category(of: CocoaError(.fileWriteNoPermission)) == .permission
                    && TextFileSaveFailure.category(of: posix(EROFS)) == .permission, "Permission")
        try require(TextFileSaveFailure.category(of: CocoaError(.fileNoSuchFile)) == .missing && TextFileSaveFailure.category(of: CocoaError(.fileReadNoSuchFile)) == .missing
                    && TextFileSaveFailure.category(of: posix(ENOENT)) == .missing, "Deleted underneath")
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileWriteUnknown.rawValue, userInfo: [NSUnderlyingErrorKey: posix(ENOSPC)])
        try require(TextFileSaveFailure.category(of: wrapped) == .diskFull, "A POSIX error wrapped by Cocoa is found")
        try require(TextFileSaveFailure.category(of: posix(EIO)) == .other, "Anything else")
        let message = TextFileSaveFailure.message(for: posix(ENOSPC), file: "main.swift")
        try require(message.contains("main.swift") && message.contains("Free some space") && message.contains("edits are still here"), "The message names the file and the next action")
        print("PASS save failures")
    }

    static func trail() throws {
        var trail = EditorTrail<String>()
        try require(!trail.canGoBack && trail.willReturn() == nil, "A fresh trail has nowhere to go back to")
        trail.willOpen(from: "A:1")
        trail.didChange()
        trail.willOpen(from: "B:7")
        trail.didChange()
        try require(trail.stops == ["A:1", "B:7"] && trail.canGoBack, "Each definition remembers where it was left")
        try require(trail.willReturn() == "B:7", "Back returns to the last stop")
        trail.didChange()
        try require(trail.stops == ["A:1"], "The stop is consumed once the file changed")
        trail.willOpen(from: "C:2")
        trail.willOpen(from: "D:3")
        trail.didChange()
        try require(trail.stops == ["A:1", "D:3"], "A request that was cancelled leaves no stop behind")
        trail.willOpen(from: "E:9")
        trail.cancel()
        trail.didChange()
        try require(trail.stops == ["A:1", "D:3"], "A cancelled request leaves nothing for a later change to push")
        print("PASS editor trail")
    }

    static func highlighting() throws {
        let swift = EditorLanguage.of(URL(fileURLWithPath: "/tmp/File.swift"))
        try require(swift?.name == "Swift" && swift?.commentPrefix == "//", "Swift files are recognised")
        try require(EditorLanguage.of(URL(fileURLWithPath: "/tmp/Dockerfile"))?.commentPrefix == "#" && EditorLanguage.of(URL(fileURLWithPath: "/tmp/x.unknown")) == nil,
                    "Languages come from the file name or extension")
        let code = "let a = 1\n/* block\ncomment */\nlet b = \"s\" // end\n" as NSString
        let all = SyntaxHighlighter.tokens(in: code, visible: NSRange(location: 0, length: code.length), language: swift!)
        try require(all.contains { $0.kind == .keyword } && all.contains { $0.kind == .comment && code.substring(with: $0.range).hasPrefix("/*") }
                    && all.contains { $0.kind == .string } && all.contains { $0.kind == .number }, "Tokens cover keywords, comments, strings and numbers")
        let tail = SyntaxHighlighter.tokens(in: code, visible: NSRange(location: 20, length: code.length - 20), language: swift!)
        try require(!tail.isEmpty && tail.allSatisfy { NSIntersectionRange($0.range, NSRange(location: 20, length: code.length - 20)).length > 0 }
                    && !tail.contains { $0.kind == .number }, "Only tokens that reach the visible range are returned")
        let middle = SyntaxHighlighter.tokens(in: code, visible: NSRange(location: 22, length: 10), language: swift!)
        try require(middle.contains { $0.kind == .comment }, "A block comment opened above the visible lines still colours them")
        try require(SyntaxHighlighter.tokens(in: code, visible: NSRange(location: 0, length: code.length), language: EditorLanguage.of(URL(fileURLWithPath: "/a.md"))!).isEmpty,
                    "Languages without a tokenizer are left plain")
        let long = String(repeating: "x", count: 500_000) as NSString
        let region = SyntaxHighlighter.region(in: long, visible: NSRange(location: 250_000, length: 100))
        try require(region.length <= 2 * SyntaxHighlighter.maximumRegion + 100, "A very long line is only tokenised around the visible part")
        print("PASS incremental highlighting")
    }

    static func performance() throws {
        let line = "    let value = compute(\"text\", 42) // trailing comment with keyword return\n"
        let source = String(repeating: line, count: 20_000)
        let text = source as NSString
        let clock = ContinuousClock()
        let swift = EditorLanguage.of(URL(fileURLWithPath: "/a.swift"))!
        var index = LineIndex("" as NSString)
        let indexTime = clock.measure { index = LineIndex(text) }
        let visibleTime = clock.measure {
            for step in 0..<100 { _ = SyntaxHighlighter.tokens(in: text, visible: NSRange(location: step * 20_000, length: 4_000), language: swift) }
        }
        var format = TextFileFormat("")
        let formatTime = clock.measure { format = TextFileFormat(source) }
        let wholeFileTime = clock.measure { _ = SessionCodeTokens.parse(source, language: "swift") }
        try require(index.count == 20_001 && format.indentation == .spaces(4), "The benchmark input is the expected shape")
        let milliseconds = { (duration: Duration) in Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000 }
        print("BENCH \(source.utf8.count / 1024) KiB, 20,000 lines: line index \(milliseconds(indexTime)) ms, format detection \(milliseconds(formatTime)) ms, "
              + "visible-region tokens \(milliseconds(visibleTime) / 100) ms per scroll step, whole-file tokenisation (not used) \(milliseconds(wholeFileTime)) ms")
        try require(milliseconds(indexTime) < 50 && milliseconds(visibleTime) / 100 < 25 && milliseconds(formatTime) < 50, "Editor hot paths stay fast")
        print("PASS editor performance")
    }
}

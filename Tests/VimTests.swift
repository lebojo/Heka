import Foundation

@MainActor final class TestBuffer: VimBuffer {
    var content: NSMutableString
    var cursor = 0
    var selection = NSRange(location: 0, length: 0)
    private var undoStack: [(String, Int)] = []
    private var redoStack: [(String, Int)] = []

    init(_ text: String, cursor: Int = 0) {
        content = NSMutableString(string: text)
        self.cursor = cursor
    }

    var text: NSString { content }

    func replace(_ range: NSRange, with string: String) {
        undoStack.append((content as String, cursor))
        redoStack = []
        content.replaceCharacters(in: range, with: string)
    }

    func undo() {
        guard let (text, position) = undoStack.popLast() else { return }
        redoStack.append((content as String, cursor))
        content = NSMutableString(string: text)
        cursor = position
    }

    func redo() {
        guard let (text, position) = redoStack.popLast() else { return }
        undoStack.append((content as String, cursor))
        content = NSMutableString(string: text)
        cursor = position
    }
}

@main struct VimTests {
    struct Case {
        let name: String
        let text: String
        let keys: String
        let result: String
        let cursor: Int
        var start = 0
    }

    static func keys(_ sequence: String) -> [VimKey] {
        var result: [VimKey] = []
        var iterator = sequence.makeIterator()
        while let character = iterator.next() {
            switch character {
            case "\n": result.append(.enter)
            case "\u{1B}": result.append(.escape)
            case "\u{7F}": result.append(.backspace)
            case "\u{12}": result.append(.control("r"))
            default: result.append(.character(character))
            }
        }
        return result
    }

    @MainActor static func run(_ text: String, _ sequence: String, start: Int = 0, typed: Bool = true) -> (TestBuffer, VimEngine, [VimEvent]) {
        let buffer = TestBuffer(text, cursor: start)
        let engine = VimEngine()
        var events: [VimEvent] = []
        for key in keys(sequence) {
            let result = engine.handle(key, in: buffer)
            events += result.events
            if !result.isHandled && typed, engine.mode == .insert { type(key, buffer) }
        }
        return (buffer, engine, events)
    }

    @MainActor static func type(_ key: VimKey, _ buffer: TestBuffer) {
        switch key {
        case .character(let character): buffer.content.replaceCharacters(in: NSRange(location: buffer.cursor, length: 0), with: String(character)); buffer.cursor += 1
        case .enter: buffer.content.replaceCharacters(in: NSRange(location: buffer.cursor, length: 0), with: "\n"); buffer.cursor += 1
        case .backspace: if buffer.cursor > 0 { buffer.content.replaceCharacters(in: NSRange(location: buffer.cursor - 1, length: 1), with: ""); buffer.cursor -= 1 }
        default: break
        }
    }

    @MainActor static func main() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        var failures: [String] = []
        let cases: [Case] = [
            Case(name: "l moves right", text: "hello", keys: "ll", result: "hello", cursor: 2),
            Case(name: "l stops at the last character", text: "hi", keys: "lll", result: "hi", cursor: 1),
            Case(name: "h stops at the line start", text: "hi", keys: "hh", result: "hi", cursor: 0, start: 1),
            Case(name: "counts move further", text: "abcdef", keys: "3l", result: "abcdef", cursor: 3),
            Case(name: "j and k keep the column", text: "abcd\nab\nabcd", keys: "$jj", result: "abcd\nab\nabcd", cursor: 11),
            Case(name: "j then k returns to the column", text: "abcd\nab\nabcd", keys: "lljk", result: "abcd\nab\nabcd", cursor: 2),
            Case(name: "w moves to the next word", text: "foo bar.baz", keys: "w", result: "foo bar.baz", cursor: 4),
            Case(name: "w stops at punctuation", text: "foo bar.baz", keys: "ww", result: "foo bar.baz", cursor: 7),
            Case(name: "w crosses lines", text: "foo\nbar", keys: "w", result: "foo\nbar", cursor: 4),
            Case(name: "2w", text: "a b c d", keys: "2w", result: "a b c d", cursor: 4),
            Case(name: "b goes back a word", text: "foo bar", keys: "b", result: "foo bar", cursor: 4, start: 6),
            Case(name: "b at a word start goes to the previous word", text: "foo bar", keys: "b", result: "foo bar", cursor: 0, start: 4),
            Case(name: "e goes to the end of the word", text: "foo bar", keys: "e", result: "foo bar", cursor: 2),
            Case(name: "ee goes to the next word end", text: "foo bar", keys: "ee", result: "foo bar", cursor: 6),
            Case(name: "0 and $", text: "  hello", keys: "$0", result: "  hello", cursor: 0, start: 3),
            Case(name: "$ lands on the last character", text: "hello\nx", keys: "$", result: "hello\nx", cursor: 4),
            Case(name: "^ goes to the first non-blank", text: "   hi", keys: "^", result: "   hi", cursor: 3),
            Case(name: "G goes to the last line", text: "a\nb\nc", keys: "G", result: "a\nb\nc", cursor: 4),
            Case(name: "G ignores the final newline", text: "a\nb\n", keys: "G", result: "a\nb\n", cursor: 2),
            Case(name: "2G goes to a line", text: "a\nb\nc", keys: "2G", result: "a\nb\nc", cursor: 2),
            Case(name: "gg goes to the top", text: "a\nb\nc", keys: "gg", result: "a\nb\nc", cursor: 0, start: 4),
            Case(name: "3gg", text: "a\nb\nc\nd", keys: "3gg", result: "a\nb\nc\nd", cursor: 4),
            Case(name: "f finds a character", text: "a,b,c", keys: "f,", result: "a,b,c", cursor: 1),
            Case(name: "2f finds the second", text: "a,b,c", keys: "2f,", result: "a,b,c", cursor: 3),
            Case(name: "t stops before", text: "a,b,c", keys: "t,", result: "a,b,c", cursor: 0, start: 0),
            Case(name: "t from the left", text: "abc,d", keys: "t,", result: "abc,d", cursor: 2),
            Case(name: "f then ; repeats", text: "a,b,c", keys: "f,;", result: "a,b,c", cursor: 3),
            Case(name: "f then , reverses", text: "a,b,c", keys: "f,;,", result: "a,b,c", cursor: 1),
            Case(name: "F searches backwards", text: "a,b,c", keys: "F,", result: "a,b,c", cursor: 3, start: 4),
            Case(name: "dw", text: "foo bar baz", keys: "dw", result: "bar baz", cursor: 0),
            Case(name: "d2w", text: "a b c d", keys: "d2w", result: "c d", cursor: 0),
            Case(name: "2dw", text: "a b c d", keys: "2dw", result: "c d", cursor: 0),
            Case(name: "dw on the last word keeps the line break", text: "foo bar\nbaz", keys: "dw", result: "foo \nbaz", cursor: 3, start: 4),
            Case(name: "de", text: "foo bar", keys: "de", result: " bar", cursor: 0),
            Case(name: "db", text: "foo bar", keys: "db", result: "foo ar", cursor: 4, start: 5),
            Case(name: "d$", text: "foo bar", keys: "d$", result: "foo ", cursor: 3, start: 4),
            Case(name: "D", text: "foo bar\nx", keys: "D", result: "\nx", cursor: 0),
            Case(name: "d0", text: "foo bar", keys: "d0", result: "bar", cursor: 0, start: 4),
            Case(name: "dd", text: "a\nb\nc", keys: "dd", result: "b\nc", cursor: 0),
            Case(name: "dd on the last line", text: "a\nb\nc", keys: "dd", result: "a\nb", cursor: 2, start: 4),
            Case(name: "2dd", text: "a\nb\nc\nd", keys: "2dd", result: "c\nd", cursor: 0),
            Case(name: "dj", text: "a\nb\nc", keys: "dj", result: "c", cursor: 0),
            Case(name: "dk", text: "a\nb\nc", keys: "dk", result: "c", cursor: 0, start: 2),
            Case(name: "dG", text: "a\nb\nc", keys: "dG", result: "a", cursor: 0, start: 2),
            Case(name: "dgg", text: "a\nb\nc", keys: "dgg", result: "c", cursor: 0, start: 2),
            Case(name: "x", text: "abc", keys: "x", result: "bc", cursor: 0),
            Case(name: "3x", text: "abcdef", keys: "3x", result: "def", cursor: 0),
            Case(name: "x at the end of a line", text: "ab\ncd", keys: "$x", result: "a\ncd", cursor: 0),
            Case(name: "x on an empty line does nothing", text: "\nab", keys: "x", result: "\nab", cursor: 0),
            Case(name: "df", text: "a,b,c", keys: "df,", result: "b,c", cursor: 0),
            Case(name: "dt", text: "a,b,c", keys: "dt,", result: ",b,c", cursor: 0),
            Case(name: "d/ searches", text: "foo bar baz", keys: "d/baz\n", result: "baz", cursor: 0),
            Case(name: "diw", text: "foo bar baz", keys: "diw", result: " bar baz", cursor: 0),
            Case(name: "diw in the middle", text: "foo bar baz", keys: "diw", result: "foo  baz", cursor: 4, start: 5),
            Case(name: "daw", text: "foo bar baz", keys: "daw", result: "foo baz", cursor: 4, start: 5),
            Case(name: "daw at the end takes the space before", text: "foo bar", keys: "daw", result: "foo", cursor: 2, start: 5),
            Case(name: "ci\"", text: "say \"hi there\" now", keys: "ci\"yo\u{1B}", result: "say \"yo\" now", cursor: 6, start: 7),
            Case(name: "di\" from before the quote", text: "x = \"abc\"", keys: "di\"", result: "x = \"\"", cursor: 5),
            Case(name: "da\"", text: "say \"hi\" now", keys: "da\"", result: "say  now", cursor: 4, start: 6),
            Case(name: "di(", text: "f(a, b)", keys: "di(", result: "f()", cursor: 2, start: 3),
            Case(name: "da(", text: "f(a, b) x", keys: "da(", result: "f x", cursor: 1, start: 3),
            Case(name: "di( with nesting", text: "f(a(b), c)", keys: "di(", result: "f()", cursor: 2, start: 8),
            Case(name: "di( on the opening bracket", text: "f(a)", keys: "di(", result: "f()", cursor: 2, start: 1),
            Case(name: "di{ across lines", text: "{\n  a\n}", keys: "di{", result: "{}", cursor: 1, start: 4),
            Case(name: "ci[", text: "x[1, 2]", keys: "ci[9\u{1B}", result: "x[9]", cursor: 2, start: 3),
            Case(name: "di( without brackets does nothing", text: "abc", keys: "di(", result: "abc", cursor: 0),
            Case(name: "cw", text: "foo bar", keys: "cwxy\u{1B}", result: "xy bar", cursor: 1),
            Case(name: "cw on the last letter of a word", text: "foo bar", keys: "cwX\u{1B}", result: "foX bar", cursor: 2, start: 2),
            Case(name: "ce", text: "foo bar", keys: "cebaz\u{1B}", result: "baz bar", cursor: 2),
            Case(name: "cc", text: "a\nbcd\ne", keys: "ccX\u{1B}", result: "a\nX\ne", cursor: 2, start: 2),
            Case(name: "C", text: "foo bar", keys: "CX\u{1B}", result: "fooX", cursor: 3, start: 3),
            Case(name: "s", text: "abc", keys: "sX\u{1B}", result: "Xbc", cursor: 0),
            Case(name: "yw p", text: "foo bar", keys: "ywP", result: "foo foo bar", cursor: 3),
            Case(name: "yy p", text: "a\nb", keys: "yyp", result: "a\na\nb", cursor: 2),
            Case(name: "yy P", text: "a\nb", keys: "jyyP", result: "a\nb\nb", cursor: 2),
            Case(name: "yy p on the last line without a newline", text: "a\nb", keys: "jyyp", result: "a\nb\nb", cursor: 4),
            Case(name: "3p", text: "ab", keys: "yl3p", result: "aaaab", cursor: 3),
            Case(name: "dd p", text: "a\nb\nc", keys: "ddp", result: "b\na\nc", cursor: 2),
            Case(name: "x p swaps", text: "abc", keys: "xp", result: "bac", cursor: 1),
            Case(name: "P at the start", text: "bc", keys: "ylP", result: "bbc", cursor: 0),
            Case(name: "p with an empty register", text: "a", keys: "p", result: "a", cursor: 0),
            Case(name: "yiw then p", text: "foo bar", keys: "yiwwp", result: "foo bfooar", cursor: 7),
            Case(name: "u undoes", text: "foo bar", keys: "dwu", result: "foo bar", cursor: 0),
            Case(name: "u twice", text: "a b c", keys: "dwdwuu", result: "a b c", cursor: 0),
            Case(name: "ctrl-r redoes", text: "a b c", keys: "dwu\u{12}", result: "b c", cursor: 0),
            Case(name: ". repeats dw", text: "a b c d", keys: "dw.", result: "c d", cursor: 0),
            Case(name: ". repeats x", text: "abcd", keys: "x.", result: "cd", cursor: 0),
            Case(name: ". repeats an insert", text: "a\nb", keys: "AX\u{1B}j.", result: "aX\nbX", cursor: 4, start: 0),
            Case(name: ". ignores a visual change", text: "ab cd ef", keys: "vlcx\u{1B}.", result: "x cd ef", cursor: 0),
            Case(name: "2dgg goes to line 2", text: "a\nb\nc\nd", keys: "2dgg", result: "a\nd", cursor: 2, start: 4),
            Case(name: ". repeats cw", text: "foo bar baz", keys: "cwX\u{1B}w.", result: "X X baz", cursor: 2),
            Case(name: ". repeats dd with its count", text: "a\nb\nc\nd\ne", keys: "2dd.", result: "e", cursor: 0),
            Case(name: "i inserts", text: "ac", keys: "ib\u{1B}", result: "bac", cursor: 0),
            Case(name: "a appends", text: "ac", keys: "ab\u{1B}", result: "abc", cursor: 1),
            Case(name: "a on an empty line", text: "\n", keys: "ab\u{1B}", result: "b\n", cursor: 0),
            Case(name: "A appends at the end", text: "ab\ncd", keys: "AX\u{1B}", result: "abX\ncd", cursor: 2),
            Case(name: "I inserts at the first non-blank", text: "  ab", keys: "IX\u{1B}", result: "  Xab", cursor: 2),
            Case(name: "o opens a line below keeping the indent", text: "  ab\ncd", keys: "oX\u{1B}", result: "  ab\n  X\ncd", cursor: 7),
            Case(name: "O opens a line above", text: "ab\ncd", keys: "jOX\u{1B}", result: "ab\nX\ncd", cursor: 3, start: 0),
            Case(name: "insert Enter and backspace", text: "", keys: "iab\ncd\u{7F}\u{1B}", result: "ab\nc", cursor: 3),
            Case(name: "escape moves the cursor left", text: "ab", keys: "A\u{1B}", result: "ab", cursor: 1),
            Case(name: "v selects and d deletes", text: "foo bar", keys: "vlld", result: " bar", cursor: 0),
            Case(name: "v y p", text: "foo bar", keys: "vlyP", result: "fofoo bar", cursor: 1),
            Case(name: "viw", text: "foo bar", keys: "wviwd", result: "foo ", cursor: 3),
            Case(name: "vi( then c", text: "f(ab)", keys: "lvi(cX\u{1B}", result: "f(X)", cursor: 2, start: 0),
            Case(name: "V selects lines", text: "a\nb\nc", keys: "Vjd", result: "c", cursor: 0),
            Case(name: "V y p", text: "a\nb", keys: "VyP", result: "a\na\nb", cursor: 0),
            Case(name: "v o swaps ends", text: "abcd", keys: "lvlohd", result: "d", cursor: 0),
            Case(name: "v p replaces the selection", text: "foo bar", keys: "yiwwviwp", result: "foo foo", cursor: 6),
            Case(name: "visual escape", text: "ab", keys: "v\u{1B}x", result: "b", cursor: 0),
            Case(name: "/ searches forward", text: "a foo b foo", keys: "/foo\n", result: "a foo b foo", cursor: 2),
            Case(name: "n repeats", text: "a foo b foo", keys: "/foo\nn", result: "a foo b foo", cursor: 8),
            Case(name: "n wraps around", text: "foo a foo", keys: "/foo\nn", result: "foo a foo", cursor: 0),
            Case(name: "N reverses", text: "a foo b foo", keys: "/foo\nnN", result: "a foo b foo", cursor: 2),
            Case(name: "search not found", text: "abc", keys: "/zzz\n", result: "abc", cursor: 0),
            Case(name: ":N goes to a line", text: "a\nb\nc", keys: ":2\n", result: "a\nb\nc", cursor: 2),
            Case(name: ":N beyond the end", text: "a\nb\nc", keys: ":99\n", result: "a\nb\nc", cursor: 4),
            Case(name: "unknown keys are swallowed in normal mode", text: "abc", keys: "Zq", result: "abc", cursor: 0),
            Case(name: "an operator is cancelled by escape", text: "abc", keys: "d\u{1B}x", result: "bc", cursor: 0),
            Case(name: "a failed text object cancels the operator", text: "abc", keys: "di(x", result: "bc", cursor: 0),
            Case(name: "emoji are single characters", text: "a😀b", keys: "lx", result: "ab", cursor: 1),
        ]
        for test in cases {
            let (buffer, _, _) = run(test.text, test.keys, start: test.start)
            let result = buffer.content as String
            if result != test.result || buffer.cursor != test.cursor {
                failures.append("\(test.name): got \(result.debugDescription) cursor \(buffer.cursor), wanted \(test.result.debugDescription) cursor \(test.cursor)")
            }
        }
        let (_, engine, events) = run("a", ":w\n:q\n:q!\n:wq\n:x\n")
        let expected: [VimEvent] = [.write, .quit(force: false), .quit(force: true), .writeAndQuit, .writeAndQuit]
        if events != expected { failures.append("ex commands: \(events)") }
        if engine.mode != .normal || engine.commandLine != nil { failures.append("the command line closes after Enter") }
        let (_, typing, _) = run("abc", ":wq")
        if typing.commandLine != ":wq" || typing.status != ":wq" { failures.append("the command line is shown while typing: \(typing.status)") }
        let (_, unknown, _) = run("abc", ":frobnicate\n")
        if unknown.message == nil { failures.append("an unknown ex command is explained") }
        let (_, modes, _) = run("abc", "v")
        if modes.mode != .visual || modes.status != "VISUAL" { failures.append("visual mode in the status") }
        let (_, line, _) = run("abc", "V")
        if line.mode != .visualLine { failures.append("visual line mode") }
        let (_, insert, _) = run("abc", "i", typed: false)
        if insert.mode != .insert || insert.status != "INSERT" { failures.append("insert mode in the status") }
        let (_, count, _) = run("abc", "2d")
        if count.status != "NORMAL  2d" { failures.append("pending keys are shown: \(count.status)") }
        let (_, passthrough, _) = run("abc", "i")
        _ = passthrough
        let probe = TestBuffer("abc")
        let probeEngine = VimEngine()
        _ = probeEngine.handle(.character("i"), in: probe)
        if probeEngine.handle(.character("x"), in: probe).isHandled { failures.append("insert mode lets typed characters through") }
        if !probeEngine.handle(.escape, in: probe).isHandled { failures.append("escape is handled in insert mode") }
        if !failures.isEmpty { throw NSError(domain: "FAIL: Vim engine\n" + failures.joined(separator: "\n"), code: 1) }
        print("PASS Vim engine: \(cases.count) key sequences")
        try performance()
    }

    @MainActor static func performance() throws {
        let text = String(repeating: "    let value = compute(\"text\", 42) // comment\n", count: 20_000)
        let buffer = TestBuffer(text)
        let engine = VimEngine()
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<200 {
                for key in keys("jjwwdwu") { _ = engine.handle(key, in: buffer) }
            }
        }
        let milliseconds = Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000
        print("BENCH Vim engine on a \(text.utf8.count / 1024) KiB file: \(milliseconds / 1400) ms per key (jjwwdwu x 200)")
        if milliseconds / 1400 > 10 { throw NSError(domain: "FAIL: Vim keys are slow", code: 1) }
        print("PASS Vim engine performance")
    }
}

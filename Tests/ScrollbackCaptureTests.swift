import AppKit
import SwiftTerm
import SwiftUI

extension SwiftUI.Color {
    static let surface = SwiftUI.Color(nsColor: .textBackgroundColor)
    static let textPrimary = SwiftUI.Color.primary
}

@MainActor private final class Receiver: TerminalProcessReceiver {
    var received = 0
    func terminalReceived(_ slice: ArraySlice<UInt8>) { received += 1 }
    func terminalUsedLocally() {}
    func terminalResized() {}
    func terminalTitleChanged(_ title: String) {}
    func terminalProcessEnded(exitCode: Int32?) {}
}

@main @MainActor struct ScrollbackCaptureTests {
    static func require(_ condition: Bool, _ message: String) {
        precondition(condition, message)
    }

    static func view(columns: Int = 80, rows: Int = 24) -> ActivityTerminalView {
        let view = ActivityTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        view.remoteGrid = TerminalGridSize(columns: columns, rows: rows)
        return view
    }

    static func feed(_ view: ActivityTerminalView, lines: Int) {
        var text = ""
        for index in 0..<lines { text += "\u{1b}[3\(index % 7 + 1)mline \(index) \u{1b}[1mbold\u{1b}[0m \u{4e16}\u{754c}\r\n" }
        view.feed(byteArray: Array(text.utf8)[...])
    }

    static func main() async {
        let source = view()
        feed(source, lines: 100)
        source.feed(text: "$ ls\r\nfile\r\n$ ")
        source.feed(text: "\u{1b}[?1049h\u{1b}[2J\u{1b}[HFULL SCREEN TUI")
        let capture = TerminalScrollbackCapture(view: source)
        let data = capture.encoded(lines: 5000, savedAt: .now)
        require(data != nil, "The normal buffer is captured")
        let saved = try! TerminalScrollback.decode(data!)
        let text = String(decoding: saved.body, as: UTF8.self)
        require(text.contains("line 99") && text.contains("$ ls") && !text.contains("FULL SCREEN TUI"), "The alternate screen is not saved")
        require(text.contains("\u{1b}[") && !text.contains("\u{1b}]"), "Styles are kept, palette changes are not")
        print("PASS capture keeps the normal buffer with styles")

        let target = view()
        target.changeScrollback(2000)
        let receiver = Receiver()
        target.receiver = receiver
        target.replay(saved)
        require(receiver.received == 0 && target.lastOutput == .distantPast, "A replay is neither output nor activity")
        let restored = target.recentLines(400)
        require(restored.contains("line 0 bold") && restored.contains("line 99 bold 世界") && restored.contains("$ ls\nfile\n$"), "Content and scrollback come back: \(restored.suffix(300))")
        require(restored.contains("— restored from") || restored.contains("— restauré"), "The separator is written")
        let rows = target.terminalContentSnapshot(region: .all, buffer: .normal)?.rows ?? []
        require(rows.contains { $0.cells.contains { $0.attribute.fg != Attribute.Color.defaultColor } }, "Colors are restored")
        print("PASS replay restores content before new output, not counted as activity")

        let narrow = view(columns: 40)
        narrow.replay(saved)
        require(narrow.recentLines(400).contains("line 99 bold"), "A narrower terminal still shows the content")

        let big = view(columns: 120, rows: 40)
        big.changeScrollback(5000)
        feed(big, lines: 5000)
        let bigCapture = TerminalScrollbackCapture(view: big)
        let clock = ContinuousClock()
        var encoded: Data?
        let duration = clock.measure { encoded = bigCapture.encoded(lines: 5000, savedAt: .now) }
        let copy = clock.measure { _ = big.terminalContentSnapshot(region: .history(maximumScrollbackRows: 5000), buffer: .normal) }
        let bytes = encoded?.count ?? 0
        let twenty = (0..<20).map { _ -> TerminalScrollbackCapture in
            let terminal = view(columns: 120, rows: 40)
            terminal.changeScrollback(2000)
            feed(terminal, lines: 2000)
            return TerminalScrollbackCapture(view: terminal)
        }
        let store = TerminalScrollbackStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("heka-sb-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: store.directory) }
        let jobs = twenty.map { TerminalScrollbackJob(id: UUID(), revision: 1, capture: $0) }
        let started = ContinuousClock.now
        let outcome = await store.persist(jobs, lines: 2000, removing: [], keeping: [])
        let quit = ContinuousClock.now - started
        let total = jobs.reduce(0) { $0 + ((try? Data(contentsOf: store.fileURL(for: $1.id)).count) ?? 0) }
        require(outcome.saved.count == 20 && outcome.firstError == nil, "Twenty terminals are saved")
        print("BENCH 20 terminals of 2000 lines saved in parallel: \(quit), \(total) bytes on disk")
        let replayView = view(columns: 120, rows: 40)
        replayView.changeScrollback(5000)
        let replayed = clock.measure { replayView.replay(try! TerminalScrollback.decode(encoded!)) }
        print("BENCH 5000-line buffer: snapshot copy under the terminal lock \(copy), snapshot+encode \(duration), \(bytes) bytes, decode+replay \(replayed)")
        require(bytes > 0 && bytes <= TerminalScrollback.maximumFileBytes, "The file stays under the cap")
        require(copy < .milliseconds(600), "Copying 5,000 lines under the terminal lock takes \(copy): the bound is for the Debug SwiftTerm the suite links, about 4x the 0.14 s measured")
        require(duration < .milliseconds(1_500), "Snapshot and encode of 5,000 lines takes \(duration)")
        require(quit < .seconds(6), "Saving twenty terminals of 2,000 lines at quit takes \(quit): the bound is for the Debug SwiftTerm on a shared CI runner, which measured 3.2 s")
    }
}

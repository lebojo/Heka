import Foundation

@MainActor final class FakeKeyMonitor: DictationKeyMonitoring {
    var isActive = false
    var pushToTalk = false
    var escape: (@MainActor () -> Void)?
    var release: (@MainActor () -> Void)?

    func begin(pushToTalk: Bool, onEscape: @escaping @MainActor () -> Void, onRelease: @escaping @MainActor () -> Void) {
        isActive = true
        self.pushToTalk = pushToTalk
        escape = onEscape
        release = onRelease
    }

    func end() { isActive = false }
}

@MainActor final class FakeComposers: DictationComposerOutput {
    var appended: [(String, UUID)] = []

    func appendDictation(_ text: String, to terminal: UUID) { appended.append((text, terminal)) }
}

@MainActor final class FakeTerminals: DictationTerminalOutput {
    var typed: [(String, UUID)] = []
    var error: Error?

    func typeDictation(_ text: String, into terminal: UUID) async throws {
        if let error { throw error }
        typed.append((text, terminal))
    }
}

final class FakeDictationSession: DictationSession, @unchecked Sendable {
    let events: AsyncThrowingStream<DictationEvent, Error>
    let continuation: AsyncThrowingStream<DictationEvent, Error>.Continuation
    nonisolated(unsafe) var finished = false
    nonisolated(unsafe) var cancelled = false

    init() { (events, continuation) = AsyncThrowingStream.makeStream(of: DictationEvent.self, throwing: Error.self) }

    func finish() {
        finished = true
        continuation.finish()
    }

    func cancel() {
        cancelled = true
        continuation.finish()
    }
}

struct FakeDictationRecognizer: DictationRecognizer {
    let session: FakeDictationSession
    var failure: DictationFailure?
    var delay: Duration = .zero

    func supportedLocales() async -> [Locale] { [Locale(identifier: "en_US")] }
    func modelStatus(for locale: Locale) async -> DictationModelStatus { .installed }
    func installModel(for locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        progress(0.5)
        progress(1)
    }

    func startSession(locale: Locale) async throws -> any DictationSession {
        if delay > .zero { try await Task.sleep(for: delay) }
        if let failure { throw failure }
        return session
    }
}

@main enum DictationTests {
    struct Failure: LocalizedError, CustomStringConvertible {
        let description: String
        var errorDescription: String? { description }
    }

    static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw Failure(description: "FAIL: " + message) }
    }

    @MainActor static func eventually(_ message: String, _ condition: () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw Failure(description: "FAIL: timed out waiting for " + message)
    }

    static let mountedComposer = UUID()
    @MainActor static let composers = FakeComposers()

    @MainActor static func make(_ recognizer: FakeDictationRecognizer, defaults: UserDefaults) -> (DictationController, FakeKeyMonitor, FakeTerminals) {
        let keys = FakeKeyMonitor()
        let terminals = FakeTerminals()
        let controller = DictationController(defaults: defaults, keys: keys) { recognizer }
        controller.terminals = terminals
        controller.composers = composers
        controller.composerAppeared(mountedComposer)
        return (controller, keys, terminals)
    }

    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        try stateMachine()
        try transcript()
        try insertion()
        try settings()
        try await controllerFlows()
        try await benchmarks()
        print("PASS dictation")
    }

    static func stateMachine() throws {
        var state = DictationState.idle
        try require(state.applying(.stop) == .idle && state.applying(.finished) == .idle, "An idle state ignores stop and finished")
        state = state.applying(.start)
        try require(state == .preparing && state.isActive, "Start prepares")
        try require(state.applying(.start) == .preparing, "A second start does nothing")
        try require(state.applying(.cancel) == .idle && state.applying(.stop) == .idle, "Preparing can be cancelled or stopped")
        state = state.applying(.prepared)
        try require(state == .listening, "Prepared listens")
        try require(state.applying(.cancel) == .idle, "Listening can be cancelled")
        try require(state.applying(.finished) == .idle, "A recognizer that ends by itself goes back to idle")
        state = state.applying(.stop)
        try require(state == .finishing && state.applying(.stop) == .finishing, "Stop finishes, once")
        try require(state.applying(.finished) == .idle && state.applying(.cancel) == .idle, "Finishing ends or is cancelled")
        for from in [DictationState.idle, .preparing, .listening, .finishing] {
            try require(from.applying(.failed(.noInputDevice)) == .failed(.noInputDevice), "An error from \(from) is shown")
        }
        let failed = DictationState.failed(.noInputDevice)
        try require(!failed.isActive && failed.applying(.start) == .preparing && failed.applying(.cancel) == .idle,
                    "A failure can be dismissed or retried")
        try require(failed.applying(.prepared) == failed && failed.applying(.finished) == failed, "A failure ignores late events")
        try require(DictationFailure.microphoneDenied.recovery == .openMicrophoneSettings
                        && DictationFailure.speechRecognitionDenied.recovery == .openSpeechSettings
                        && DictationFailure.modelNotInstalled("fr_FR").recovery == .downloadModel("fr_FR")
                        && DictationFailure.noInputDevice.recovery == .none, "Failures offer their recovery action")
        try require(DictationFailure.allMessagesAreFilled, "Every failure has a message")
        print("PASS dictation state machine")
    }

    static func transcript() throws {
        var transcript = DictationTranscript()
        try require(transcript.insertion == nil && transcript.live.isEmpty, "A new transcript is empty")
        transcript.apply(.partial("hel"))
        transcript.apply(.partial("hello wor"))
        try require(transcript.live == "hello wor" && transcript.insertion == nil, "Partial text is shown but never inserted")
        transcript.apply(.final("Hello world."))
        try require(transcript.live == "Hello world." && transcript.insertion == "Hello world.", "A final replaces the partial")
        transcript.apply(.partial("how are"))
        try require(transcript.live == "Hello world. how are" && transcript.insertion == "Hello world.", "A partial follows the finals")
        transcript.apply(.level(0.4))
        transcript.apply(.final("  \n "))
        try require(transcript.insertion == "Hello world." && transcript.partial.isEmpty, "A blank final adds nothing")
        transcript.apply(.partial("how are you"))
        transcript.promotePartial()
        try require(transcript.insertion == "Hello world. how are you", "A leftover partial can be kept after an error")
        print("PASS dictation transcript")
    }

    static func insertion() throws {
        try require(DictationInsertion.normalized("  a\tb\n\nc\u{1b}[201~d  ") == "a b c [201~d", "Control characters and newlines become spaces")
        try require(DictationInsertion.terminalInput("ls\r-la") == "ls -la " && !DictationInsertion.terminalInput("x\n").contains("\n"),
                    "Terminal input never contains a Return or an escape")
        let empty = DictationInsertion.inserting("hello", into: "", at: nil)
        try require(empty == .init(text: "hello", caret: 5), "Dictation fills an empty composer")
        let appended = DictationInsertion.inserting("world", into: "hello", at: nil)
        try require(appended == .init(text: "hello world", caret: 11), "Dictation appends after existing text with a space")
        let text = "hello world"
        let middle = text.index(text.startIndex, offsetBy: 5)
        let inserted = DictationInsertion.inserting("big", into: text, at: middle..<middle)
        try require(inserted == .init(text: "hello big world", caret: 9), "Dictation inserts at the insertion point")
        let tight = DictationInsertion.inserting("big", into: "helloworld", at: middle..<middle)
        try require(tight.text == "hello big world", "Dictation separates both neighbours")
        let replaced = DictationInsertion.inserting("there", into: "hello world", at: middle..<text.endIndex)
        try require(replaced.text == "hello there", "A selection is replaced")
        let longer = "a much longer text"
        let stale = longer.index(longer.endIndex, offsetBy: -2)..<longer.endIndex
        try require(DictationInsertion.inserting("x", into: "ab", at: stale).text == "ab x", "A stale selection from a longer text is clamped")
        let afterSpace = DictationInsertion.inserting("x", into: "a ", at: nil)
        try require(afterSpace.text == "a x", "No double space after a space")
        try require(DictationInsertion.inserting("  ", into: "keep", at: nil).text == "keep", "Blank dictation changes nothing")
        let emoji = "😀 ok"
        let emojiEnd = emoji.index(emoji.startIndex, offsetBy: 1)
        try require(DictationInsertion.inserting("hi", into: emoji, at: emojiEnd..<emojiEnd).caret == 4, "The caret counts characters")

        let command = KeyCombination("m", modifiers: [.command, .shift])
        try require(command.isReleased(keyUp: "M") && !command.isReleased(keyUp: "x") && !command.isReleased(keyUp: nil), "Releasing the key ends push to talk")
        try require(command.isReleased(whileHolding: [.shift]) && !command.isReleased(whileHolding: [.shift, .command, .option]),
                    "Releasing a modifier ends push to talk")
        try require(!KeyCombination(.named(.space)).isReleased(keyUp: " "), "Named keys end with their modifiers only")
        try require(DictationMeter.level(rms: 0) == 0 && DictationMeter.level(rms: 1) == 1 && DictationMeter.level(rms: 0.1) > 0.5 && DictationMeter.level(rms: 0.1) < 0.7
                        && DictationMeter.level(rms: 0.00001) == 0, "The meter maps loudness to 0...1")
        try require(DictationInsertion.inserting("世界", into: "你好", at: nil, joiner: "").text == "你好世界", "No space is inserted between phrases of a language written without spaces")
        var japanese = DictationTranscript(joiner: DictationSettings(language: "ja-JP").joiner)
        japanese.apply(.final("こんにちは"))
        japanese.apply(.final("世界"))
        try require(japanese.insertion == "こんにちは世界" && DictationSettings(language: "en-US").joiner == " " && DictationSettings(language: "th-TH").joiner == "",
                    "Phrases are joined without a space for Japanese and Thai, with one for English")
        print("PASS dictation insertion")
    }

    static func settings() throws {
        let suite = "Heka.DictationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try require(DictationSettings(defaults: defaults) == DictationSettings(), "Defaults are toggle and the system language")
        defaults.set("pushToTalk", forKey: DictationSettings.modeKey)
        defaults.set(" fr_FR ", forKey: DictationSettings.languageKey)
        let stored = DictationSettings(defaults: defaults)
        try require(stored.mode == .pushToTalk && stored.language == "fr_FR" && stored.locale.identifier == "fr_FR", "Stored settings are read")
        defaults.set("walkie", forKey: DictationSettings.modeKey)
        defaults.set(Data([1]), forKey: DictationSettings.languageKey)
        try require(DictationSettings(defaults: defaults) == DictationSettings(), "Unreadable settings fall back to defaults")
        print("PASS dictation settings")

        struct Boom: Error, Equatable {
            let number: Int
        }
        var attempts: [Bool] = []
        var restarts = 0
        try DictationStartRetry.run({ isRetry in
            attempts.append(isRetry)
            if !isRetry { throw DictationStartRetry.ConfigurationChanged() }
        }, beforeRetry: { restarts += 1 })
        try require(attempts == [false, true] && restarts == 1, "An audio configuration change during the start restarts the engine once: \(attempts)")
        attempts = []
        restarts = 0
        try DictationStartRetry.run({ attempts.append($0) }, beforeRetry: { restarts += 1 })
        try require(attempts == [false] && restarts == 0, "A start that works is not repeated")
        var thrown: Boom?
        do {
            try DictationStartRetry.run({ isRetry in throw Boom(number: isRetry ? 2 : 1) }, beforeRetry: {})
        } catch { thrown = error as? Boom }
        try require(thrown == Boom(number: 2), "A second failure shows its own error, not the first")
        print("PASS dictation start retry")
    }

    @MainActor static func controllerFlows() async throws {
        let suite = "Heka.DictationFlow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let composer = mountedComposer
        let terminal = UUID()

        var session = FakeDictationSession()
        var (controller, keys, terminals) = make(FakeDictationRecognizer(session: session), defaults: defaults)
        controller.press(in: nil)
        try require(controller.state == .failed(.noTarget) && !keys.isActive, "Dictating with nowhere to type shows why")
        controller.dismiss()
        try require(controller.state == .idle && !controller.isVisible, "A failure is dismissed")

        controller.press(in: .composer(composer))
        try require(controller.state == .preparing && keys.isActive, "Press starts preparing and listens for Escape")
        try await eventually("listening") { controller.state == .listening }
        session.continuation.yield(.partial("hello"))
        session.continuation.yield(.final("Hello there."))
        session.continuation.yield(.partial("how"))
        try await eventually("transcript") { controller.transcript.live == "Hello there. how" }
        try require(controller.delivery == nil, "Nothing is inserted while listening")
        controller.press(in: .composer(composer), isRepeat: true)
        try require(controller.state == .listening, "A repeating key does not stop dictation")
        controller.press(in: .composer(composer))
        try require(controller.state == .finishing && session.finished, "A second press stops")
        try await eventually("idle") { controller.state == .idle }
        try require(controller.delivery?.text == "Hello there." && controller.delivery?.target == .composer(composer)
                        && !keys.isActive,
                    "Only the final text is delivered to the composer")

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session), defaults: defaults)
        controller.press(in: .composer(composer))
        try await eventually("listening") { controller.state == .listening }
        session.continuation.yield(.final("Never inserted"))
        try await eventually("final") { controller.transcript.insertion != nil }
        keys.escape?()
        try require(controller.state == .idle && session.cancelled && controller.delivery == nil && controller.transcript.insertion == nil && !keys.isActive,
                    "Escape cancels and inserts nothing")

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session), defaults: defaults)
        defaults.set("pushToTalk", forKey: DictationSettings.modeKey)
        controller.press(in: .terminal(terminal))
        try await eventually("listening") { controller.state == .listening }
        try require(keys.pushToTalk, "Push to talk asks the monitor for the key release")
        session.continuation.yield(.final("ls dash la"))
        try await eventually("final") { controller.transcript.insertion != nil }
        keys.release?()
        try await eventually("typed") { controller.state == .idle }
        try require(terminals.typed.count == 1 && terminals.typed[0].0 == "ls dash la " && terminals.typed[0].1 == terminal, "Terminal text is typed without a Return")
        defaults.removeObject(forKey: DictationSettings.modeKey)

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session), defaults: defaults)
        terminals.error = Failure(description: "gone")
        controller.press(in: .terminal(terminal))
        try await eventually("listening") { controller.state == .listening }
        session.continuation.yield(.final("hello"))
        try await eventually("final") { controller.transcript.insertion != nil }
        controller.stop()
        try await eventually("failure") { if case .failed = controller.state { true } else { false } }
        try require(controller.state == .failed(.terminalInputFailed("gone")), "A terminal that refuses the text is reported")

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session), defaults: defaults)
        controller.press(in: .composer(composer))
        try await eventually("listening") { controller.state == .listening }
        session.continuation.yield(.final("kept"))
        session.continuation.yield(.partial("and this"))
        try await eventually("partial") { controller.transcript.partial == "and this" }
        session.continuation.finish(throwing: DictationFailure.deviceDisconnected(keptText: false))
        try await eventually("failure") { if case .failed = controller.state { true } else { false } }
        try require(controller.state == .failed(.deviceDisconnected(keptText: true)) && controller.delivery?.text == "kept and this" && !keys.isActive,
                    "A disconnected microphone keeps what was recognized")

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session, failure: .modelNotInstalled("fr_FR")), defaults: defaults)
        controller.press(in: .composer(composer))
        try await eventually("failure") { if case .failed = controller.state { true } else { false } }
        try require(controller.state == .failed(.modelNotInstalled("fr_FR")) && !keys.isActive && controller.delivery == nil, "A missing model fails while preparing")
        controller.downloadModel(for: "fr_FR")
        try await eventually("download") { controller.download == .installed("fr_FR") }
        try require(controller.state == .idle, "Downloading the model clears the failure")
        controller.dismiss()
        try require(controller.download == nil, "The download notice is dismissed")

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session), defaults: defaults)
        let gone = UUID()
        controller.press(in: .composer(gone))
        try await eventually("listening") { controller.state == .listening }
        session.continuation.yield(.final("left behind"))
        try await eventually("final") { controller.transcript.insertion != nil }
        controller.stop()
        try await eventually("idle") { controller.state == .idle }
        try require(controller.delivery == nil && composers.appended.count == 1 && composers.appended[0].0 == "left behind" && composers.appended[0].1 == gone,
                    "Text for a chat field that left the screen goes into its draft")
        controller.composerDisappeared(composer)
        try require(controller.focusedComposer == nil, "A composer that disappears is forgotten")

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session, delay: .milliseconds(200)), defaults: defaults)
        controller.press(in: .composer(composer))
        try require(controller.state == .preparing, "Slow preparation shows as preparing")
        controller.press(in: .composer(composer))
        try require(controller.state == .idle && !keys.isActive, "Pressing again while preparing cancels")
        try await Task.sleep(for: .milliseconds(350))
        try require(controller.state == .idle && controller.delivery == nil, "A cancelled preparation never starts listening")

        session = FakeDictationSession()
        (controller, keys, terminals) = make(FakeDictationRecognizer(session: session), defaults: defaults)
        try require(controller.state == .idle && !keys.isActive, "An unused controller does nothing")
        print("PASS dictation controller flows")
    }

    @MainActor static func benchmarks() async throws {
        let clock = ContinuousClock()
        let sentence = "the quick brown fox jumps over the lazy dog\n"
        let long = String(repeating: sentence, count: 2_000)
        let normalizing = clock.measure { _ = DictationInsertion.normalized(long) }
        var transcript = DictationTranscript()
        let applying = clock.measure {
            for index in 0..<10_000 { transcript.apply(index.isMultiple(of: 10) ? .final("word") : .partial("partial \(index)")) }
        }
        let existing = String(repeating: "a ", count: 20_000)
        let middle = existing.index(existing.startIndex, offsetBy: 20_000)
        let inserting = clock.measure { _ = DictationInsertion.inserting("hello world", into: existing, at: middle..<middle) }
        try require(normalizing < .milliseconds(250) && applying < .milliseconds(250) && inserting < .milliseconds(100),
                    "Dictation text handling stays fast: normalize 90 KB \(normalizing), 10k events \(applying), insert in 40 KB \(inserting)")
        print("PASS dictation timings: normalize 90 KB \(normalizing), 10k events \(applying), insert in 40 KB \(inserting)")
    }
}

extension DictationFailure {
    static var allMessagesAreFilled: Bool {
        let all: [DictationFailure] = [.noTarget, .microphoneDenied, .microphoneRestricted, .speechRecognitionDenied, .speechRecognitionRestricted,
                                       .noInputDevice, .deviceDisconnected(keptText: true), .deviceDisconnected(keptText: false),
                                       .unsupportedLocale("xx"), .onDeviceUnavailable("xx"), .modelNotInstalled("xx"), .modelDownloadFailed("x"),
                                       .recognizerFailed("x"), .terminalInputFailed("x"), .finishTimedOut]
        return all.allSatisfy { !$0.message.isEmpty }
    }
}

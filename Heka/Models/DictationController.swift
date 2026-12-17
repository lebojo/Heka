import Foundation
import Observation

@MainActor
@Observable
final class DictationController {
    private static let levelInterval = Duration.milliseconds(80)
    private static let finishTimeout = Duration.seconds(5)

    private(set) var state = DictationState.idle
    private(set) var transcript = DictationTranscript()
    private(set) var level: Float = 0
    private(set) var delivery: DictationDelivery?
    private(set) var download: DictationModelDownload?
    private(set) var target: DictationTarget?
    private(set) var windowID: UUID?
    var focusedComposer: UUID?
    var composerWindow: UUID?
    @ObservationIgnored var terminals: (any DictationTerminalOutput)?
    @ObservationIgnored var composers: (any DictationComposerOutput)?
    @ObservationIgnored private var mountedComposers: Set<UUID> = []

    @ObservationIgnored private let makeRecognizer: @MainActor () -> any DictationRecognizer
    @ObservationIgnored private let keys: any DictationKeyMonitoring
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var storedRecognizer: (any DictationRecognizer)?
    @ObservationIgnored private var session: (any DictationSession)?
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var downloadTask: Task<Void, Never>?
    @ObservationIgnored private var runID = UUID()
    @ObservationIgnored private var lastLevelUpdate = ContinuousClock.now

    init(defaults: UserDefaults = .standard, keys: any DictationKeyMonitoring,
         recognizer: @escaping @MainActor () -> any DictationRecognizer) {
        self.defaults = defaults
        self.keys = keys
        makeRecognizer = recognizer
    }

    var recognizer: any DictationRecognizer {
        if let storedRecognizer { return storedRecognizer }
        let made = makeRecognizer()
        storedRecognizer = made
        return made
    }

    var isVisible: Bool { state != .idle || download != nil }

    func press(in target: DictationTarget?, window: UUID? = nil, isRepeat: Bool = false) {
        guard !isRepeat else { return }
        switch state {
        case .idle, .failed: start(in: target, window: window)
        case .preparing: cancel()
        case .listening: stop()
        case .finishing: break
        }
    }

    func start(in target: DictationTarget?, window: UUID? = nil) {
        guard !state.isActive else { return }
        download = nil
        guard let target else {
            state = state.applying(.failed(.noTarget))
            return
        }
        let settings = DictationSettings(defaults: defaults)
        self.target = target
        windowID = window
        transcript = DictationTranscript(joiner: settings.joiner)
        level = 0
        state = state.applying(.start)
        let id = UUID()
        runID = id
        keys.begin(pushToTalk: settings.mode == .pushToTalk, onEscape: { [weak self] in self?.cancel() },
                   onRelease: { [weak self] in self?.stop() })
        run = Task { await listen(locale: settings.locale, id: id) }
    }

    func stop() {
        switch state {
        case .preparing: cancel()
        case .listening:
            state = state.applying(.stop)
            session?.finish()
            let id = runID
            watchdog = Task {
                try? await Task.sleep(for: Self.finishTimeout)
                guard !Task.isCancelled, runID == id, state == .finishing else { return }
                watchdog = nil
                run?.cancel()
                await fail(.finishTimedOut)
            }
        default: break
        }
    }

    func cancel() {
        guard state.isActive else {
            if case .failed = state { state = state.applying(.cancel) }
            download = nil
            return
        }
        run?.cancel()
        teardown()
        transcript = DictationTranscript()
        state = state.applying(.cancel)
    }

    func dismiss() {
        if state.isActive { cancel() } else {
            state = .idle
            download = nil
        }
    }

    func composerAppeared(_ terminal: UUID) {
        mountedComposers.insert(terminal)
    }

    func composerDisappeared(_ terminal: UUID) {
        mountedComposers.remove(terminal)
        if focusedComposer == terminal {
            focusedComposer = nil
            composerWindow = nil
        }
    }

    func downloadModel(for identifier: String) {
        guard downloadTask == nil else { return }
        if case .failed = state { state = .idle }
        download = .downloading(identifier, 0)
        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer { downloadTask = nil }
            do {
                try await recognizer.installModel(for: Locale(identifier: identifier)) { [weak self] fraction in
                    Task { @MainActor in self?.updateDownload(identifier, fraction) }
                }
                download = .installed(identifier)
            } catch is CancellationError {
                download = nil
            } catch {
                download = nil
                if !state.isActive { state = .failed(.modelDownloadFailed(Self.reason(error))) }
            }
        }
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    func deliverTerminalText(_ text: String, to terminal: UUID) async -> DictationFailure? {
        guard let terminals else { return .terminalInputFailed(String(localized: "No terminal is available.")) }
        do {
            try await terminals.typeDictation(DictationInsertion.terminalInput(text, joiner: DictationSettings(defaults: defaults).joiner), into: terminal)
            return nil
        } catch {
            return .terminalInputFailed(Self.reason(error))
        }
    }

    private func updateDownload(_ identifier: String, _ fraction: Double) {
        guard case .downloading(_, let current) = download, fraction - current >= 0.01 || fraction >= 1 else { return }
        download = .downloading(identifier, fraction)
    }

    private func listen(locale: Locale, id: UUID) async {
        do {
            let session = try await recognizer.startSession(locale: locale)
            guard runID == id, state == .preparing else {
                session.cancel()
                return
            }
            self.session = session
            state = state.applying(.prepared)
            for try await event in session.events {
                guard runID == id else { return }
                receive(event)
            }
            guard runID == id else { return }
            await complete()
        } catch {
            guard runID == id, !(error is CancellationError) else { return }
            await fail(error as? DictationFailure ?? .recognizerFailed(Self.reason(error)))
        }
    }

    private func receive(_ event: DictationEvent) {
        guard case .level(let value) = event else {
            transcript.apply(event)
            return
        }
        let now = ContinuousClock.now
        guard state == .listening, now - lastLevelUpdate >= Self.levelInterval else { return }
        lastLevelUpdate = now
        level = value
    }

    private func complete() async {
        teardown()
        let failure = await insertTranscript()
        transcript = DictationTranscript()
        state = failure.map { state.applying(.failed($0)) } ?? state.applying(.finished)
    }

    private func fail(_ failure: DictationFailure) async {
        teardown()
        transcript.promotePartial()
        let inserted = transcript.insertion != nil
        let insertionFailure = await insertTranscript()
        var shown = failure
        if case .deviceDisconnected = failure { shown = .deviceDisconnected(keptText: inserted && insertionFailure == nil) }
        transcript = DictationTranscript()
        state = state.applying(.failed(insertionFailure ?? shown))
    }

    private func insertTranscript() async -> DictationFailure? {
        guard let text = transcript.insertion, let target else { return nil }
        switch target {
        case .composer(let id) where mountedComposers.contains(id): delivery = DictationDelivery(text: text, target: target)
        case .composer(let id):
            guard let composers else { return .recognizerFailed(String(localized: "The chat message field is no longer available.")) }
            composers.appendDictation(text, to: id)
        case .terminal(let id): return await deliverTerminalText(text, to: id)
        }
        return nil
    }

    private func teardown() {
        runID = UUID()
        run = nil
        watchdog?.cancel()
        watchdog = nil
        session?.cancel()
        session = nil
        keys.end()
        level = 0
    }

    private static func reason(_ error: Error) -> String {
        error.localizedDescription
    }
}

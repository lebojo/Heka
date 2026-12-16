import AVFoundation
import Speech
import os

@available(macOS 26, *)
struct SpeechAnalyzerRecognizer: DictationRecognizer {
    func supportedLocales() async -> [Locale] {
        await SpeechTranscriber.supportedLocales
    }

    func modelStatus(for locale: Locale) async -> DictationModelStatus {
        guard let transcriber = await transcriber(for: locale) else { return .unsupported }
        switch await AssetInventory.status(forModules: [transcriber]) {
        case .installed: return .installed
        case .downloading: return .downloading
        case .supported: return .downloadable
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    func installModel(for locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let transcriber = await transcriber(for: locale) else { throw DictationFailure.unsupportedLocale(locale.identifier) }
        try await reserve(locale)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) else { return }
        let observation = request.progress.observe(\.fractionCompleted, options: [.initial, .new]) { value, _ in
            progress(value.fractionCompleted)
        }
        defer { observation.invalidate() }
        let installation = request.progress
        try await withTaskCancellationHandler {
            try await request.downloadAndInstall()
        } onCancel: {
            installation.cancel()
        }
        try Task.checkCancellation()
    }

    func startSession(locale: Locale) async throws -> any DictationSession {
        try await DictationPermissions.requireMicrophone()
        guard let transcriber = await transcriber(for: locale) else { throw DictationFailure.unsupportedLocale(locale.identifier) }
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw DictationFailure.modelNotInstalled(locale.identifier)
        }
        try await reserve(locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw DictationFailure.unsupportedLocale(locale.identifier)
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (inputs, builder) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(256))
        let session = SpeechAnalyzerSession(analyzer: analyzer, transcriber: transcriber, inputs: builder)
        do {
            try await analyzer.start(inputSequence: inputs)
            try session.startCapture(format: format)
        } catch {
            session.cancel()
            throw error as? DictationFailure ?? DictationFailure.recognizerFailed(error.localizedDescription)
        }
        return session
    }

    /// The analyzer refuses a locale the app has not reserved ("unallocated locales"); the system caps the number of reservations.
    private func reserve(_ locale: Locale) async throws {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw DictationFailure.unsupportedLocale(locale.identifier) }
        let reserved = await AssetInventory.reservedLocales
        if reserved.contains(where: { $0.identifier(.bcp47) == supported.identifier(.bcp47) }) { return }
        if reserved.count >= AssetInventory.maximumReservedLocales, let oldest = reserved.first {
            _ = await AssetInventory.release(reservedLocale: oldest)
        }
        do { _ = try await AssetInventory.reserve(locale: supported) } catch {
            throw DictationFailure.recognizerFailed(error.localizedDescription)
        }
    }

    private func transcriber(for locale: Locale) async -> SpeechTranscriber? {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }
        return SpeechTranscriber(locale: supported, preset: .progressiveTranscription)
    }
}

@available(macOS 26, *)
final class SpeechAnalyzerSession: DictationSession, @unchecked Sendable {
    let events: AsyncThrowingStream<DictationEvent, Error>

    private let continuation: AsyncThrowingStream<DictationEvent, Error>.Continuation
    private let analyzer: SpeechAnalyzer
    private let inputs: AsyncStream<AnalyzerInput>.Continuation
    private let capture = DictationAudioCapture()
    private let isInterrupted = OSAllocatedUnfairLock(initialState: false)
    private let isEnded = OSAllocatedUnfairLock(initialState: false)
    private let results: Task<Void, Never>

    init(analyzer: SpeechAnalyzer, transcriber: SpeechTranscriber, inputs: AsyncStream<AnalyzerInput>.Continuation) {
        let (events, continuation) = AsyncThrowingStream.makeStream(of: DictationEvent.self, throwing: Error.self,
                                                                     bufferingPolicy: .bufferingNewest(64))
        self.events = events
        self.continuation = continuation
        self.analyzer = analyzer
        self.inputs = inputs
        let interrupted = isInterrupted
        results = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    continuation.yield(result.isFinal ? .final(text) : .partial(text))
                }
                if interrupted.withLock({ $0 }) { continuation.finish(throwing: DictationFailure.deviceDisconnected(keptText: false)) }
                else { continuation.finish() }
            } catch is CancellationError {
                continuation.finish()
            } catch {
                continuation.finish(throwing: DictationFailure.recognizerFailed(error.localizedDescription))
            }
        }
    }

    func startCapture(format: AVAudioFormat) throws {
        let inputs = inputs
        let continuation = continuation
        try capture.start(converting: format, onBuffer: { inputs.yield(AnalyzerInput(buffer: $0)) },
                          onLevel: { continuation.yield(.level($0)) },
                          onInterruption: { [weak self] in self?.interrupt() })
    }

    func finish() {
        guard endCapture() else { return }
        let analyzer = analyzer
        let continuation = continuation
        Task {
            do { try await analyzer.finalizeAndFinishThroughEndOfInput() }
            catch { continuation.finish(throwing: DictationFailure.recognizerFailed(error.localizedDescription)) }
        }
    }

    func cancel() {
        _ = endCapture()
        results.cancel()
        continuation.finish()
        let analyzer = analyzer
        Task { await analyzer.cancelAndFinishNow() }
    }

    private func interrupt() {
        isInterrupted.withLock { $0 = true }
        finish()
    }

    private func endCapture() -> Bool {
        capture.stop()
        inputs.finish()
        return isEnded.withLock { ended in
            defer { ended = true }
            return !ended
        }
    }
}

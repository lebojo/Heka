import AVFoundation
import Speech
import os

struct LegacySpeechRecognizer: DictationRecognizer {
    func supportedLocales() async -> [Locale] {
        await Task.detached {
            SFSpeechRecognizer.supportedLocales().filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
                .sorted { $0.identifier < $1.identifier }
        }.value
    }

    func modelStatus(for locale: Locale) async -> DictationModelStatus {
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { return .unsupported }
        return recognizer.supportsOnDeviceRecognition ? .installed : .unsupported
    }

    func installModel(for locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        throw DictationFailure.onDeviceUnavailable(locale.identifier)
    }

    func startSession(locale: Locale) async throws -> any DictationSession {
        try await DictationPermissions.requireMicrophone()
        try await DictationPermissions.requireSpeechRecognition()
        guard let recognizer = SFSpeechRecognizer(locale: locale) else { throw DictationFailure.unsupportedLocale(locale.identifier) }
        guard recognizer.supportsOnDeviceRecognition else { throw DictationFailure.onDeviceUnavailable(locale.identifier) }
        guard recognizer.isAvailable else {
            throw DictationFailure.recognizerFailed(String(localized: "The speech recognizer isn’t available right now. Try again in a moment."))
        }
        let session = LegacySpeechSession(recognizer: recognizer)
        do { try session.start() } catch {
            session.cancel()
            throw error
        }
        return session
    }
}

final class LegacySpeechSession: DictationSession, @unchecked Sendable {
    let events: AsyncThrowingStream<DictationEvent, Error>

    private let continuation: AsyncThrowingStream<DictationEvent, Error>.Continuation
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let capture = DictationAudioCapture()
    private let lock = NSLock()
    private nonisolated(unsafe) var task: SFSpeechRecognitionTask?
    private let isInterrupted = OSAllocatedUnfairLock(initialState: false)
    private let isCancelled = OSAllocatedUnfairLock(initialState: false)

    init(recognizer: SFSpeechRecognizer) {
        (events, continuation) = AsyncThrowingStream.makeStream(of: DictationEvent.self, throwing: Error.self, bufferingPolicy: .bufferingNewest(64))
        self.recognizer = recognizer
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
    }

    func start() throws {
        let continuation = continuation
        let interrupted = isInterrupted
        let cancelled = isCancelled
        let latest = OSAllocatedUnfairLock(initialState: "")
        let recognition = recognizer.recognitionTask(with: request) { result, error in
            if let result {
                let text = result.bestTranscription.formattedString
                latest.withLock { $0 = result.isFinal ? "" : text }
                continuation.yield(result.isFinal ? .final(text) : .partial(text))
                if result.isFinal { Self.end(continuation, interrupted: interrupted) }
            } else if let error {
                guard !cancelled.withLock({ $0 }) else { return }
                if Self.isNoSpeech(error) { return Self.end(continuation, interrupted: interrupted) }
                let kept = latest.withLock { $0 }
                if !kept.isEmpty { continuation.yield(.final(kept)) }
                continuation.finish(throwing: DictationFailure.recognizerFailed(error.localizedDescription))
            }
        }
        lock.withLock { task = recognition }
        let request = DictationUnsafeBox(request)
        try capture.start(converting: nil, onBuffer: { request.value.append($0) }, onLevel: { continuation.yield(.level($0)) },
                          onInterruption: { [weak self] in self?.interrupt() })
    }

    func finish() {
        capture.stop()
        request.endAudio()
    }

    func cancel() {
        isCancelled.withLock { $0 = true }
        capture.stop()
        lock.withLock { task }?.cancel()
        continuation.finish()
    }

    private func interrupt() {
        isInterrupted.withLock { $0 = true }
        finish()
    }

    private static func end(_ continuation: AsyncThrowingStream<DictationEvent, Error>.Continuation, interrupted: OSAllocatedUnfairLock<Bool>) {
        if interrupted.withLock({ $0 }) { continuation.finish(throwing: DictationFailure.deviceDisconnected(keptText: false)) }
        else { continuation.finish() }
    }

    private static func isNoSpeech(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == "kAFAssistantErrorDomain" && error.code == 1110
    }
}

enum DictationRecognizers {
    static func make() -> any DictationRecognizer {
        if #available(macOS 26, *), SpeechTranscriber.isAvailable { return SpeechAnalyzerRecognizer() }
        return LegacySpeechRecognizer()
    }
}

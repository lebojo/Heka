import Foundation

enum DictationEvent: Equatable, Sendable {
    case level(Float)
    case partial(String)
    case final(String)
}

enum DictationModelStatus: Equatable, Sendable {
    case installed
    case downloadable
    case downloading
    case unsupported
}

enum DictationTarget: Equatable, Sendable {
    case composer(UUID)
    case terminal(UUID)
}

struct DictationDelivery: Equatable, Sendable {
    let id = UUID()
    let text: String
    let target: DictationTarget
}

enum DictationModelDownload: Equatable, Sendable {
    case downloading(String, Double)
    case installed(String)
}

protocol DictationSession: Sendable {
    var events: AsyncThrowingStream<DictationEvent, Error> { get }
    func finish()
    func cancel()
}

protocol DictationRecognizer: Sendable {
    func supportedLocales() async -> [Locale]
    func modelStatus(for locale: Locale) async -> DictationModelStatus
    func installModel(for locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws
    func startSession(locale: Locale) async throws -> any DictationSession
}

@MainActor protocol DictationTerminalOutput: AnyObject {
    func typeDictation(_ text: String, into terminal: UUID) async throws
}

@MainActor protocol DictationComposerOutput: AnyObject {
    func appendDictation(_ text: String, to terminal: UUID)
}

@MainActor protocol DictationKeyMonitoring: AnyObject {
    func begin(pushToTalk: Bool, onEscape: @escaping @MainActor () -> Void, onRelease: @escaping @MainActor () -> Void)
    func end()
}

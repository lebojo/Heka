import Foundation

struct LanguageServerLifecycle: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case idle
        case starting
        case ready
        case indexing(String?)
        case timedOut
        case crashed(String)
        case unavailable(String)
        case failed(String)
    }

    enum Event: Equatable, Sendable {
        case requested
        case started
        case progressBegan(String?)
        case progressEnded
        case responded
        case requestTimedOut
        case exited(String)
        case startFailed(String)
        case missing(String)
        case idleTimeout
        case editorsClosed
    }

    enum Action: Equatable, Sendable {
        case launch, shutdown, none
    }

    static let maximumRestarts = 3
    static let healthyPeriod: TimeInterval = 600

    private(set) var state = State.idle
    private(set) var restarts = 0
    private var activeProgress = 0
    private var startedAt: Date?

    var isRunning: Bool {
        switch state {
        case .ready, .indexing, .timedOut, .starting: true
        case .idle, .crashed, .unavailable, .failed: false
        }
    }

    mutating func handle(_ event: Event, now: Date = Date()) -> Action {
        switch (event, state) {
        case (.requested, .idle), (.requested, .crashed):
            state = .starting
            return .launch
        case (.started, .starting):
            startedAt = now
            state = .ready
        case (.progressBegan(let title), .ready), (.progressBegan(let title), .indexing), (.progressBegan(let title), .timedOut):
            activeProgress += 1
            state = .indexing(title)
        case (.progressEnded, .indexing), (.progressEnded, .ready), (.progressEnded, .timedOut):
            activeProgress = max(0, activeProgress - 1)
            if activeProgress == 0, case .indexing = state { state = .ready }
        case (.responded, .timedOut):
            state = .ready
        case (.requestTimedOut, .ready), (.requestTimedOut, .indexing):
            state = .timedOut
        case (.exited(let diagnostic), _) where isRunning:
            activeProgress = 0
            if let startedAt, now.timeIntervalSince(startedAt) >= Self.healthyPeriod { restarts = 0 }
            startedAt = nil
            restarts += 1
            let reason = diagnostic.isEmpty ? String(localized: "It stopped without a message.") : diagnostic
            state = restarts > Self.maximumRestarts
                ? .failed(String(localized: "The language server stopped \(restarts) times. \(reason) Close this editor and open the file again to start a new one."))
                : .crashed(reason)
        case (.startFailed(let message), .starting):
            state = .failed(message)
        case (.missing(let message), .starting):
            state = .unavailable(message)
        case (.idleTimeout, _) where isRunning, (.editorsClosed, _) where isRunning:
            activeProgress = 0
            state = .idle
            return .shutdown
        default:
            break
        }
        return .none
    }
}

import Foundation

enum DictationFailure: Error, Equatable, Sendable {
    enum Recovery: Equatable, Sendable {
        case none
        case openMicrophoneSettings
        case openSpeechSettings
        case downloadModel(String)
    }

    case noTarget
    case microphoneDenied
    case microphoneRestricted
    case speechRecognitionDenied
    case speechRecognitionRestricted
    case noInputDevice
    case deviceDisconnected(keptText: Bool)
    case unsupportedLocale(String)
    case onDeviceUnavailable(String)
    case modelNotInstalled(String)
    case modelDownloadFailed(String)
    case recognizerFailed(String)
    case terminalInputFailed(String)
    case finishTimedOut

    var message: String {
        switch self {
        case .noTarget:
            String(localized: "Click the chat message field or a terminal first, then start dictation again.")
        case .microphoneDenied:
            String(localized: "Heka can’t use the microphone. Allow Heka under Privacy & Security > Microphone, then start dictation again.")
        case .microphoneRestricted:
            String(localized: "The microphone is restricted on this Mac (for example by a device management profile), so Heka can’t listen.")
        case .speechRecognitionDenied:
            String(localized: "Heka isn’t allowed to use speech recognition. Allow Heka under Privacy & Security > Speech Recognition, then start dictation again.")
        case .speechRecognitionRestricted:
            String(localized: "Speech recognition is restricted on this Mac (for example by a device management profile), so Heka can’t transcribe.")
        case .noInputDevice:
            String(localized: "No microphone found. Connect one or choose an input in System Settings > Sound, then start dictation again.")
        case .deviceDisconnected(let keptText):
            keptText
                ? String(localized: "The microphone was disconnected or changed. What was recognized so far has been inserted. Start dictation again to continue.")
                : String(localized: "The microphone was disconnected or changed before anything was recognized. Start dictation again.")
        case .unsupportedLocale(let identifier):
            String(localized: "Dictation doesn’t support the language “\(Self.name(of: identifier))”. Choose another language in Settings > Dictation.")
        case .onDeviceUnavailable(let identifier):
            String(localized: "On-device recognition isn’t available for “\(Self.name(of: identifier))”. Heka never sends audio to a server. Choose another language in Settings > Dictation, or install this language under System Settings > Keyboard > Dictation.")
        case .modelNotInstalled(let identifier):
            String(localized: "The speech model for “\(Self.name(of: identifier))” isn’t installed yet. Download it once to dictate in this language.")
        case .modelDownloadFailed(let reason):
            String(localized: "The speech model couldn’t be downloaded: \(reason) Check your connection and try again.")
        case .recognizerFailed(let reason):
            String(localized: "Speech recognition stopped: \(reason)")
        case .terminalInputFailed(let reason):
            String(localized: "The dictated text couldn’t be typed into the terminal: \(reason)")
        case .finishTimedOut:
            String(localized: "The recognizer took too long to finish, so Heka stopped it. What was recognized so far has been inserted.")
        }
    }

    var recovery: Recovery {
        switch self {
        case .microphoneDenied: .openMicrophoneSettings
        case .speechRecognitionDenied: .openSpeechSettings
        case .modelNotInstalled(let identifier): .downloadModel(identifier)
        default: .none
        }
    }

    private static func name(of identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}

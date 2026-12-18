import AppKit
import AVFoundation
import Speech

enum DictationPermission: Equatable, Sendable {
    case granted
    case notDetermined
    case denied
    case restricted
}

enum DictationPermissions {
    static var microphone: DictationPermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        default: .denied
        }
    }

    static var speechRecognition: DictationPermission {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .granted
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        default: .denied
        }
    }

    static func requireMicrophone() async throws {
        guard AVCaptureDevice.default(for: .audio) != nil else { throw DictationFailure.noInputDevice }
        switch microphone {
        case .granted: return
        case .notDetermined: guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DictationFailure.microphoneDenied }
        case .denied: throw DictationFailure.microphoneDenied
        case .restricted: throw DictationFailure.microphoneRestricted
        }
    }

    static func requireSpeechRecognition() async throws {
        switch speechRecognition {
        case .granted: return
        case .notDetermined:
            let status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            if status == .restricted { throw DictationFailure.speechRecognitionRestricted }
            guard status == .authorized else { throw DictationFailure.speechRecognitionDenied }
        case .denied: throw DictationFailure.speechRecognitionDenied
        case .restricted: throw DictationFailure.speechRecognitionRestricted
        }
    }

    @MainActor static func openMicrophoneSettings() {
        open("Privacy_Microphone")
    }

    @MainActor static func openSpeechSettings() {
        open("Privacy_SpeechRecognition")
    }

    @MainActor private static func open(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }
}

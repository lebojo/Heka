import SwiftUI
import AppKit

struct DictationSettingsPane: View {
    @AppStorage(DictationSettings.modeKey) private var mode = DictationMode.toggle
    @AppStorage(DictationSettings.languageKey) private var language = ""

    @Environment(DictationController.self) private var dictation

    @State private var locales: [Locale] = []
    @State private var isLoadingLocales = false
    @State private var microphone = DictationPermissions.microphone
    @State private var speechRecognition = DictationPermissions.speechRecognition

    private var languageChoices: [String] {
        let identifiers = Set(locales.map(\.identifier)).union(language.isEmpty ? [] : [language])
        return identifiers.sorted { name(of: $0) < name(of: $1) }
    }

    private var usesLegacyRecognizer: Bool {
        if #available(macOS 26, *) { return false }
        return true
    }

    var body: some View {
        Form {
            Section {
                Picker("Mode", selection: $mode) {
                    Text("Press to start, press to stop").tag(DictationMode.toggle)
                    Text("Hold to talk").tag(DictationMode.pushToTalk)
                }
                Picker("Language", selection: $language) {
                    Text("System Language").tag("")
                    ForEach(languageChoices, id: \.self) { Text(name(of: $0)).tag($0) }
                }
                if isLoadingLocales { ProgressView().controlSize(.small) }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Press \(ShortcutAction.dictate.symbols) or the microphone in the chat to dictate. Text goes where the cursor is: the chat message field, or the focused terminal, and is never sent for you. Esc cancels. Change the shortcut in Shortcuts.")
            }
            Section {
                DictationPermissionRow(title: "Microphone", permission: microphone, open: DictationPermissions.openMicrophoneSettings)
                if usesLegacyRecognizer {
                    DictationPermissionRow(title: "Speech Recognition", permission: speechRecognition, open: DictationPermissions.openSpeechSettings)
                }
                DictationModelRow(identifier: language.isEmpty ? Locale.current.identifier : language)
            } header: {
                Text("Status")
            } footer: {
                Text("Audio is transcribed on this Mac and never sent to a server. Nothing is loaded until you dictate for the first time.")
            }
        }
        .formStyle(.grouped)
        .task { await loadLocales() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            microphone = DictationPermissions.microphone
            speechRecognition = DictationPermissions.speechRecognition
        }
    }

    private func name(of identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    private func loadLocales() async {
        isLoadingLocales = true
        defer { isLoadingLocales = false }
        locales = await dictation.recognizer.supportedLocales()
    }
}

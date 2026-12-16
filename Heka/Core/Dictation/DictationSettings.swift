import Foundation

enum DictationMode: String, CaseIterable, Sendable {
    case toggle
    case pushToTalk
}

struct DictationSettings: Equatable, Sendable {
    static let modeKey = "dictationMode"
    static let languageKey = "dictationLanguage"

    var mode = DictationMode.toggle
    var language = ""

    var locale: Locale { language.isEmpty ? .current : Locale(identifier: language) }

    init(mode: DictationMode = .toggle, language: String = "") {
        self.mode = mode
        self.language = language
    }

    init(defaults: UserDefaults) {
        mode = defaults.string(forKey: Self.modeKey).flatMap(DictationMode.init(rawValue:)) ?? .toggle
        language = (defaults.string(forKey: Self.languageKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

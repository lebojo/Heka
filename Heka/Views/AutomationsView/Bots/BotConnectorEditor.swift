#if os(macOS)
import SwiftUI
import AppKit

struct BotConnectorEditor: View {
    @Environment(BotEngine.self) private var engine

    @State private var isTesting = false
    @State private var result: Result<String, BotConnectorError>?
    @State private var saveError: String?

    @Binding var settings: BotConnectorSettings
    @Binding var users: String
    @Binding var channels: String
    @Binding var typed: [String: String]
    @Binding var stored: Set<String>

    let kind: BotConnectorKind
    let bot: Bot

    private var secretFields: [(account: String, title: LocalizedStringKey)] {
        switch kind {
        case .telegram: [(BotSecret.telegramToken(bot.id), "Bot token")]
        case .slack: [(BotSecret.slackBotToken(bot.id), "Bot token (xoxb-…)"), (BotSecret.slackAppToken(bot.id), "App-level token (xapp-…)")]
        case .linear: [(BotSecret.linearAccount, "Personal API key")]
        case .github: []
        }
    }

    private var channelsTitle: LocalizedStringKey {
        switch kind {
        case .telegram: "Allowed chat ids (optional)"
        case .slack: "Allowed channel ids (optional)"
        case .github, .linear: "Allowed conversations (optional)"
        }
    }

    private var usersTitle: LocalizedStringKey {
        switch kind {
        case .telegram: "Allowed Telegram user ids"
        case .slack: "Allowed Slack user ids"
        case .github: "Allowed GitHub logins"
        case .linear: "Allowed Linear user ids"
        }
    }

    var body: some View {
        Section(kind.title) {
            Toggle("Listen on \(kind.title)", isOn: $settings.isEnabled)
            if settings.isEnabled {
                DisclosureGroup("Setup") {
                    ForEach(Array(BotSetup.steps(kind).enumerated()), id: \.offset) { index, step in
                        Text("Step \(index + 1): \(step)").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if kind == .slack {
                        Text(BotSetup.slackManifest).font(.code).textSelection(.enabled)
                        Button("Copy Manifest", systemImage: "doc.on.doc") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(BotSetup.slackManifest, forType: .string)
                        }
                    }
                }
                ForEach(secretFields, id: \.account) { field in
                    SecureField(field.title, text: Binding(get: { typed[field.account] ?? "" }, set: { typed[field.account] = $0 }),
                                prompt: Text(stored.contains(field.account) ? "Saved in the keychain. Paste to replace." : "Paste it here"))
                }
                if kind.usesTrigger {
                    TextField("Trigger", text: $settings.trigger)
                }
                TextField(usersTitle, text: $users, prompt: Text("Nobody is allowed until you add someone"))
                if kind == .telegram || kind == .slack {
                    TextField(channelsTitle, text: $channels)
                }
                if BotAllowList.parse(users).isEmpty {
                    Label("Nobody is allowed yet: every request is refused.", systemImage: "lock.fill")
                        .font(.caption).foregroundStyle(Color.warning)
                }
                HStack {
                    Button("Test Connection") { test() }.disabled(isTesting)
                    if isTesting { ProgressView().controlSize(.small) }
                }
                switch result {
                case .success(let message)?: Label(message, systemImage: "checkmark.circle.fill").font(.caption).textSelection(.enabled)
                case .failure(let error)?: ErrorMessage(text: error.localizedDescription)
                case nil: EmptyView()
                }
                if let saveError { ErrorMessage(text: saveError) }
            }
        }
    }

    private func test() {
        isTesting = true
        result = nil
        saveError = nil
        Task {
            defer { isTesting = false }
            do {
                try engine.secrets.saveTyped(&typed)
                stored.formUnion(engine.secrets.stored(secretFields.map(\.account)))
            } catch {
                saveError = error.localizedDescription
                return
            }
            var draft = bot
            draft[kind] = settings
            result = await engine.test(kind, of: draft)
        }
    }
}
#endif

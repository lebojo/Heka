import SwiftUI

struct SessionNativeOptions: View {
    @Environment(SessionChat.self) private var chat

    let reported: NativeAgentOptions
    let isBusy: Bool

    private var modelLabel: String {
        String(localized: "Model", comment: "Menu that picks the agent's model in the chat composer")
    }

    private var modeLabel: String {
        String(localized: "Mode", comment: "Menu that picks the agent's mode in the chat composer")
    }

    private var effortLabel: String {
        String(localized: "Reasoning Effort", comment: "Menu that picks how much the agent reasons before answering")
    }

    private var shown: NativeAgentOptions { chat.shownNativeOptions(reported) }

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Menu {
                Picker(modelLabel, selection: Bindable(chat)[nativeModel: reported]) {
                    ForEach(shown.choices) { Text($0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(shown.modelTitle)
            }
            .help(modelLabel)
            .accessibilityLabel(modelLabel)
            .accessibilityValue(shown.modelTitle)
            if !shown.modes.isEmpty {
                Menu {
                    Picker(modeLabel, selection: Bindable(chat)[nativeMode: reported]) {
                        ForEach(shown.modeChoices) { mode in
                            Label {
                                Text(mode.name)
                                if !mode.summary.isEmpty { Text(mode.summary) }
                            } icon: {
                                Image(systemName: mode.systemImage)
                            }
                            .tag(mode.id)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(shown.modeTitle, systemImage: shown.currentMode?.systemImage ?? "slider.horizontal.3")
                        .labelStyle(.titleAndIcon)
                }
                .help(shown.currentMode?.summary ?? modeLabel)
                .accessibilityLabel(modeLabel)
                .accessibilityValue(shown.modeTitle)
            }
            if !shown.efforts.isEmpty {
                Menu {
                    Picker(effortLabel, selection: Bindable(chat)[nativeEffort: reported]) {
                        ForEach(shown.efforts, id: \.self) { Text(NativeAgentOptions.title(ofEffort: $0)).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(shown.effortTitle)
                }
                .help(effortLabel)
                .accessibilityLabel(effortLabel)
                .accessibilityValue(shown.effortTitle)
            }
        }
        .compactMenuStyle()
        .font(Font.caption)
        .disabled(isBusy)
        .onChange(of: reported) { chat.forgetRequestedNativeOptions() }
    }
}

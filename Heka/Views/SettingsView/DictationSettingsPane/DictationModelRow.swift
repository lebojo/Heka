import SwiftUI

struct DictationModelRow: View {
    @Environment(DictationController.self) private var dictation

    @State private var status: DictationModelStatus?

    let identifier: String

    private var isDownloading: Bool {
        if case .downloading(identifier, _) = dictation.download { return true }
        return false
    }

    private var downloadFraction: Double {
        if case .downloading(_, let fraction) = dictation.download { return fraction }
        return 0
    }

    private var statusText: LocalizedStringKey {
        switch status {
        case .installed: "Installed"
        case .downloadable: "Not installed"
        case .downloading: "Downloading…"
        case .unsupported: "Not available on this Mac"
        case nil: "Checking…"
        }
    }

    var body: some View {
        LabeledContent("Language model") {
            HStack(spacing: Spacing.m) {
                if isDownloading {
                    ProgressView(value: downloadFraction).frame(width: Dimension.Dictation.progressWidth)
                    Button("Cancel", role: .cancel) { dictation.cancelDownload() }
                } else {
                    Text(statusText).foregroundStyle(status == .installed ? Color.success : Color.textSecondary)
                    if status == .downloadable {
                        Button("Download") { dictation.downloadModel(for: identifier) }
                    }
                }
            }
        }
        .task(id: "\(identifier)-\(dictation.download == nil)") {
            status = await dictation.recognizer.modelStatus(for: Locale(identifier: identifier))
        }
    }
}

import SwiftUI

struct CheckRow: View {
    let title: String
    let result: String
    let url: String?
    let duration: Duration?

    private var status: (symbol: String, color: Color, title: String) {
        switch result.uppercased() {
        case "SUCCESS": ("checkmark.circle.fill", Color.success, String(localized: "Succeeded"))
        case "FAILURE", "ERROR", "TIMED_OUT", "ACTION_REQUIRED", "STARTUP_FAILURE": ("xmark.circle.fill", Color.danger, String(localized: "Failed"))
        case "CANCELLED": ("slash.circle", Color.textSecondary, String(localized: "Cancelled"))
        case "SKIPPED", "NEUTRAL": ("minus.circle", Color.textSecondary, String(localized: "Skipped"))
        default: ("clock", Color.warning, String(localized: "Pending / Running"))
        }
    }

    private var durationText: String? {
        duration?.formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
    }

    var body: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: status.symbol).foregroundStyle(status.color)
                .accessibilityLabel(status.title)
            Group {
                if let url, let destination = URL(string: url) { Link(title, destination: destination) }
                else { Text(title) }
            }
            .lineLimit(1).truncationMode(.middle)
            .layoutPriority(1)
            Text(status.title).font(.caption).foregroundStyle(Color.textSecondary).lineLimit(1)
                .padding(.leading, Spacing.s + Spacing.xs).frame(maxWidth: .infinity, alignment: .trailing)
            if let durationText {
                Text(durationText).font(.captionMono).foregroundStyle(Color.textSecondary).lineLimit(1).fixedSize()
            }
        }
        .font(.callout)
        .help([title, status.title, durationText].compactMap { $0 }.joined(separator: " · "))
    }
}

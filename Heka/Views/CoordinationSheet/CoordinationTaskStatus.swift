import SwiftUI

struct CoordinationTaskStatus: View {
    let task: CoordinationTask

    private var symbol: String {
        switch task.status {
        case .done: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        case .blocked: "exclamationmark.circle.fill"
        case .running: "circle.dotted.circle"
        case .pending: task.ready == true ? "circle.inset.filled" : "circle"
        }
    }

    private var color: Color {
        switch task.status {
        case .done: Color.success
        case .failed: Color.danger
        case .blocked: Color.warning
        case .running: Color.accentColor
        case .pending: Color.textSecondary
        }
    }

    private var title: LocalizedStringKey {
        switch task.status {
        case .done: "Done"
        case .failed: "Failed"
        case .blocked: "Blocked"
        case .running: "Running"
        case .pending: task.ready == true ? "Ready" : "Waiting"
        }
    }

    var body: some View {
        Image(systemName: symbol).foregroundStyle(color).accessibilityLabel(title).help(Text(title))
    }
}

import SwiftUI

struct DictationPermissionRow: View {
    let title: LocalizedStringKey
    let permission: DictationPermission
    let open: @MainActor () -> Void

    private var status: LocalizedStringKey {
        switch permission {
        case .granted: "Allowed"
        case .notDetermined: "Asked the first time you dictate"
        case .denied: "Not allowed"
        case .restricted: "Restricted by this Mac"
        }
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: Spacing.m) {
                Text(status).foregroundStyle(permission == .granted ? Color.success : Color.textSecondary)
                if permission == .denied {
                    Button("Open System Settings", action: open)
                }
            }
        }
    }
}

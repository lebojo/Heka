import SwiftUI

struct AgentNotificationSettingsSection: View {
    @Environment(\.openURL) private var openURL
    #if os(macOS)
    @Environment(\.appearsActive) private var appearsActive
    #else
    @Environment(\.scenePhase) private var scenePhase
    #endif

    @State private var permission: AgentNotifications.Permission?
    @State private var requestError: String?

    @Binding var settings: AgentNotificationSettings

    private var permissionCheck: String {
        #if os(macOS)
        "\(settings.notifies)|\(appearsActive)"
        #else
        "\(settings.notifies)|\(scenePhase == .active)"
        #endif
    }

    var body: some View {
        Section {
            Toggle("When an agent needs your input", isOn: $settings.needsInput)
                .task(id: permissionCheck) { await checkPermission() }
            Toggle("When an agent finishes its turn", isOn: $settings.finished)
            #if os(macOS)
            Toggle("Show the number of agents waiting for input on the Dock icon", isOn: $settings.badge)
            #endif
            if settings.notifies, permission == .denied {
                LabeledContent {
                    Button("Open Notification Settings") {
                        if let url = PlatformSettings.notificationsURL { openURL(url) }
                    }
                } label: {
                    Label("Notifications are turned off for Heka in the system settings, so none is shown.", systemImage: "bell.slash")
                        .foregroundStyle(Color.warning)
                }
            }
            if let requestError {
                Label("Heka couldn’t ask for the permission to send notifications: \(requestError)", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Color.danger)
            }
        } header: {
            Text("Notifications")
        } footer: {
            #if os(macOS)
            Text("Heka notifies you when an agent stops in a terminal you aren’t looking at. Clicking the notification opens that terminal. A finished turn that lasted less than 5 seconds isn’t announced; a request for your input always is.")
            #else
            Text("Notifications arrive only while Heka is open on this device: iOS closes the connection to the Mac as soon as the app goes to the background. They cover the sessions of the environment shown here, except the one on screen. A finished turn that lasted less than 5 seconds isn’t announced; a request for your input always is.")
            #endif
        }
    }

    private func checkPermission() async {
        guard settings.notifies else { return }
        do {
            permission = try await AgentNotifications.requestPermission()
            requestError = nil
        } catch {
            permission = await AgentNotifications.permission()
            requestError = error.localizedDescription
        }
    }
}

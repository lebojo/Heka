import SwiftUI
import UserNotifications

@main struct MobileApp: App {
    @State private var chatDrafts = ChatDrafts()

    init() {
        UNUserNotificationCenter.current().delegate = MobileNotificationResponder.shared
    }

    var body: some Scene {
        WindowGroup { MobileWorkspaceView().environment(chatDrafts) }
    }
}

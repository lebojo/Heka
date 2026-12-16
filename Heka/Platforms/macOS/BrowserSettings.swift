import Foundation

enum BrowserSettings {
    static let allowsAgentJavaScriptKey = "browserAllowsAgentJavaScript"

    static var allowsAgentJavaScript: Bool { UserDefaults.standard.bool(forKey: allowsAgentJavaScriptKey) }
}

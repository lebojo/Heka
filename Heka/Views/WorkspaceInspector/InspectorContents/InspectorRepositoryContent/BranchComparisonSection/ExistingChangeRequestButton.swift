#if os(macOS)
import SwiftUI

struct ExistingChangeRequestButton: View {
    @Environment(\.openURL) private var openURL

    let request: ChangeRequest
    let hosting: GitHosting

    private var state: String {
        request.isDraft ? String(localized: "Draft") : String(localized: "Open")
    }

    private var help: String {
        String(localized: hosting == .gitlab ? "Open the merge request in the browser" : "Open the pull request in the browser")
    }

    var body: some View {
        Button("\(hosting.changeRequestPrefix)\(request.number) · \(state)", systemImage: "arrow.triangle.pull") {
            if let url = URL(string: request.url) { openURL(url) }
        }
        .fixedSize()
        .help(help)
    }
}
#endif

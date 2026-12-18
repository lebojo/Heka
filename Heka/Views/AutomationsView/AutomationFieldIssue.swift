#if os(macOS)
import SwiftUI

struct AutomationFieldIssue: View {
    let text: String?

    var body: some View {
        if let text {
            ErrorMessage(text: text)
        }
    }
}
#endif

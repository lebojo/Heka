#if os(macOS)
import SwiftUI

struct CodeEditorNotices: View {
    let isTruncated: Bool
    let changedOnDisk: Bool
    let diskProblem: String?
    let reload: () -> Void
    let dismissChange: () -> Void

    var body: some View {
        if isTruncated {
            HStack(spacing: Spacing.m) {
                Image(systemName: "scissors")
                Text("Only the first 4 MB of this file is shown, so it is read-only. Open it in its app to see or edit all of it.")
            }
            .noticeBar()
        }
        if changedOnDisk {
            HStack(spacing: Spacing.m) {
                Image(systemName: "arrow.triangle.2.circlepath")
                Text("This file changed on disk. Your edits are kept until you reload or save.")
                Button("Reload", action: reload)
                Button("Keep My Version", action: dismissChange)
            }
            .noticeBar()
        }
        if let diskProblem {
            HStack(spacing: Spacing.m) {
                Image(systemName: "exclamationmark.triangle")
                Text("Couldn’t check this file for changes: \(diskProblem)")
            }
            .noticeBar()
        }
    }
}
#endif

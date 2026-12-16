import SwiftUI

struct CoordinationThreadsSection: View {
    let threads: [CoordinationOverview.Thread]

    var body: some View {
        if !threads.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text("Messages").font(Font.sectionTitle)
                ForEach(threads) { thread in
                    CoordinationThreadRow(thread: thread)
                }
            }
        }
    }
}
